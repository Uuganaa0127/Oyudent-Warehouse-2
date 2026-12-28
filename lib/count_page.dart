part of 'main.dart';

/// An unregistered item reported during a count. The photos stay with the
/// request until its branch registers the product.
class ProductRequest {
  ProductRequest({
    required this.id,
    required this.name,
    required this.note,
    required this.branch,
    required List<String> photos,
    required this.time,
    this.sent = false,
    this.closed,
  }) : photos = List.unmodifiable(photos);
  final String id, name, note;
  final Branch branch;
  final List<String> photos;
  final DateTime time;

  /// The server has the request. [closed] still has to be reported to it.
  bool sent;
  String? closed;

  ProductRequest.fromJson(Map<String, dynamic> json)
    : this(
        id: json['id'],
        name: json['name'],
        note: json['note'],
        branch: Branch.values.byName(json['branch']),
        photos: (json['photos'] as List).cast<String>(),
        time: DateTime.parse(json['time']),
        sent: json['sent'] == true,
        closed: json['closed'] as String?,
      );
  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'note': note,
    'branch': branch.name,
    'photos': photos,
    'time': time.toIso8601String(),
    if (sent) 'sent': true,
    'closed': ?closed,
  };
}

class StockCountPage extends StatefulWidget {
  const StockCountPage({super.key, required this.w, this.initialId});
  final Workspace w;
  final String? initialId;
  @override
  State<StockCountPage> createState() => _StockCountState();
}

enum _CountFilter { all, unchecked, variance, unplaced }

/// Received is cumulative (including inbound transfers). The running balance
/// includes outbound movements and corrections, so only compare against that.
class _LotTotals {
  int received = 0;
  Movement? last;
  void observe(Movement m) {
    if (m.type == ActionType.count) {
      last ??= m; // StockBook stores movements newest first.
    } else if (m.delta > 0 &&
        (m.type == ActionType.receive || m.type == ActionType.transfer)) {
      received += m.delta;
    }
  }
}

class _StockCountState extends State<StockCountPage> {
  Workspace get w => widget.w;
  String t(String en, String mn) => w.t(en, mn);
  final search = TextEditingController();
  _CountFilter filter = _CountFilter.all;
  String brand = '';
  int limit = 24;
  String? recent;
  @override
  void initState() {
    super.initState();
    if (widget.initialId != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final item = w.items.where((i) => i.id == widget.initialId).firstOrNull;
        final spec =
            item?.spec ??
            w.book.variants.where((v) => v.id == widget.initialId).firstOrNull;
        if (spec != null) open(spec, item);
      });
    }
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  void notify(String msg) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  String get requestKey => 'productrequest:${w.branch.name}';

  Future<void> registerMissing() async {
    final saved = await showDialog<List<Variant>>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _CatalogDialog(
        w,
        initialName: search.text.trim(),
        initialManufacturer: brand,
        draftSource: 'count',
      ),
    );
    if (!mounted || saved == null || saved.isEmpty) return;
    notify(
      t(
        'Product registered. Receive the lot before counting it.',
        'Бараа бүртгэгдлээ. Тоолохын өмнө цувралыг орлогод авна уу.',
      ),
    );
  }

  Future<void> request() async {
    final branch = w.branch;
    final key = requestKey;
    final data = w.drafts[key];
    String name = data?['name'] ?? search.text.trim(),
        note = data?['note'] ?? '';
    final photos = List<String>.from(data?['photos'] ?? const []);
    void remember() {
      w.saveDraft(
        key,
        name.trim().isEmpty && note.trim().isEmpty && photos.isEmpty
            ? null
            : {
                'name': name,
                'note': note,
                'photos': [...photos],
              },
      );
    }

    bool busy = false;
    String? error;
    final submitted = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (c) => StatefulBuilder(
        builder: (c, refresh) => _Sheet(
          title: t('Request a product', 'Барааны хүсэлт'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                t(
                  'Send this item to Add product for registration at ${w.branchName}.',
                  '${w.branchName} салбарын бараа бүртгэх хэсэгт хүсэлт илгээнэ.',
                ),
                style: txt(14, FontWeight.w400, muted),
              ),
              gap(18),
              TextFormField(
                key: const ValueKey('request-name'),
                initialValue: name,
                decoration: InputDecoration(
                  labelText: t('Product name or REF', 'Барааны нэр эсвэл REF'),
                ),
                onChanged: (s) {
                  name = s;
                  remember();
                },
              ),
              gap(15),
              TextFormField(
                key: const ValueKey('request-note'),
                initialValue: note,
                minLines: 2,
                maxLines: 4,
                decoration: InputDecoration(
                  labelText: t(
                    'Lot, shelf or notes (optional)',
                    'Цуврал, тавиур, тайлбар (заавал биш)',
                  ),
                ),
                onChanged: (s) {
                  note = s;
                  remember();
                },
              ),
              gap(16),
              _Photos(
                w: w,
                pictures: photos,
                onChanged: remember,
                busyChanged: (v) => refresh(() {
                  busy = v;
                  error = null;
                }),
              ),
              if (error != null) ...[
                gap(7),
                Text(error!, style: txt(13, FontWeight.w500, red)),
              ],
              gap(16),
              FilledButton.icon(
                key: const ValueKey('send-request'),
                onPressed: busy
                    ? null
                    : () {
                        if (photos.isEmpty && name.trim().isEmpty) {
                          refresh(
                            () => error = t(
                              'Add a photo or enter the product name.',
                              'Зураг нэмэх эсвэл барааны нэр оруулна уу.',
                            ),
                          );
                          return;
                        }
                        Navigator.pop(c, true);
                      },
                icon: const Icon(Icons.send_outlined, size: 18),
                label: Text(t('Send request', 'Хүсэлт илгээх')),
              ),
              TextButton(
                key: const ValueKey('discard-product-request'),
                onPressed: busy ? null : () => Navigator.pop(c, false),
                child: Text(t('Discard draft', 'Ноорог устгах')),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted) return;
    if (submitted != true) {
      if (submitted == false) w.saveDraft(key, null);
      setState(() {});
      await w.flushDrafts();
      return;
    }
    w.saveDraft(key, null);
    final now = DateTime.now();
    w.requests.insert(
      0,
      ProductRequest(
        id: newRecordId(),
        name: name.trim(),
        note: note.trim(),
        branch: branch,
        photos: photos,
        time: now,
      ),
    );
    w.commit();
    unawaited(w.syncInbox());
    notify(
      t(
        'Request saved in Add product for ${w.branchName}.',
        '${w.branchName} салбарын бараа бүртгэлд хүсэлт хадгаллаа.',
      ),
    );
  }

  CountRequest? get pending => w.connected ? null : w.counts.pending(w.branch);
  List<CountEntry> get draft => w.counts.draft(w.branch);
  String? countError;
  bool expanded = false;

  Future<void> open(Variant v, [Item? item, CountEntry? entry]) async {
    if (w.connected &&
        (item == null || (w.remote?.stockId(item) ?? '').isEmpty)) {
      notify(
        t(
          'Receive this lot before counting it.',
          'Энэ цувралыг эхлээд орлогод авна уу.',
        ),
      );
      return;
    }
    if (pending != null) {
      notify(
        t(
          'Review the pending count first.',
          'Хүлээгдэж буй тооллогыг эхлээд шийднэ үү.',
        ),
      );
      return;
    }
    final totals = _LotTotals();
    if (item != null) {
      entry ??= draft.where((e) => e.itemId == item.id).firstOrNull;
      for (final m in w.log.where((m) => m.itemId == item.id)) {
        totals.observe(m);
      }
    }
    final saved = await showDialog<CountEntry>(
      context: context,
      barrierDismissible: false,
      builder: (_) =>
          _CountDialog(w: w, spec: v, item: item, totals: totals, entry: entry),
    );
    if (!mounted) return;
    setState(() {
      if (saved == null) return;
      countError = null;
      filter = _CountFilter.all;
      recent = saved.itemId;
      search.clear();
      limit = 24;
    });
    if (saved != null) {
      notify(
        '${t('Added to draft', 'Ноорогт хадгаллаа')}  ·  ${saved.shelf}  ·  ${qtySigned(saved.delta)}',
      );
    }
  }

  void editEntry(String variantId, String? itemId, String? lineId) {
    final spec = w.book.variants.where((v) => v.id == variantId).firstOrNull;
    final item = w.items.where((i) => i.id == itemId).firstOrNull;
    if (spec == null || (itemId != null && item == null)) {
      notify(
        t(
          'This lot is unavailable. Remove this row and count it again.',
          'Энэ цуврал олдсонгүй. Мөрийг хасаад дахин тоолно уу.',
        ),
      );
      return;
    }
    open(spec, item, draft.where((e) => e.id == lineId).firstOrNull);
  }

  void act(void Function(Workspace) action, String done) {
    try {
      action(w);
      setState(() {
        countError = null;
        expanded = false;
      });
      w.commit();
      notify(done);
    } on StateError catch (e) {
      setState(() => countError = e.message);
    }
  }

  String stamp(DateTime d) => DateFormat('yyyy-MM-dd  HH:mm').format(d);

  String shelfLabel(String value) =>
      value.isEmpty ? t('Unassigned', 'Оноогоогүй') : value;

  String shelfChange(CountEntry entry) => entry.shelfChanged
      ? '${shelfLabel(entry.previousShelf)} → ${entry.shelf}'
      : shelfLabel(entry.shelf);

  Widget countLine(CountEntry e, {bool editable = false}) {
    final info = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        label(e.name, weight: FontWeight.w700, lines: 2),
        gap(4),
        Text(
          [e.ref, shelfChange(e), 'LOT ${e.lot}', date(e.expiry)].join('  ·  '),
          style: txt(12, FontWeight.w500, muted),
        ),
        gap(4),
        Text(
          '${nf.format(e.before)}  →  ${nf.format(e.quantity)}   (${qtySigned(e.delta)})',
          style: txt(
            15,
            FontWeight.w700,
            e.delta < 0
                ? red
                : e.delta > 0
                ? indigo
                : teal,
          ),
        ),
        gap(3),
        Text(
          '${t("Min.", "Доод")} ${e.minimum}  ·  ${cash(e.price)}  ·  ${stamp(e.time)}',
          style: txt(12, FontWeight.w400, muted),
        ),
        if (e.note.isNotEmpty) Text(e.note, style: txt(13, FontWeight.w400)),
      ],
    );
    return Column(
      children: [
        const Divider(height: 18, color: line),
        Row(
          children: [
            Expanded(child: info),
            if (editable) ...[
              IconButton(
                key: ValueKey('edit-count-${e.id}'),
                tooltip: t('Edit', 'Засах'),
                onPressed: () => editEntry(e.variantId, e.itemId, e.id),
                icon: const Icon(Icons.edit_outlined, size: 18, color: indigo),
              ),
              IconButton(
                key: ValueKey('remove-count-${e.id}'),
                tooltip: t('Remove', 'Хасах'),
                onPressed: () {
                  w.counts.remove(w.branch, e.id);
                  w.saveDraft('count:${w.branch.name}:${e.id}', null);
                  setState(() => countError = null);
                  w.commit();
                },
                icon: const Icon(Icons.delete_outline, size: 19, color: muted),
              ),
            ],
          ],
        ),
      ],
    );
  }

  Future<void> submitOnline() async {
    final batch = w.counts, branch = w.branch, session = w.session;
    if (w.sending) return;
    final snapshot = batch.draft(branch);
    String? report;
    setState(() => countError = null);
    try {
      final rows = batch.serverRows(w);
      final ok = await _saveToServer(
        context,
        w,
        (api, scope) async {
          final response = await api.submitCount(scope, rows);
          report = response['data']['id'].toString();
          if (w.session != session || w.counts != batch) return;
          for (final entry in snapshot) {
            if (batch.draft(branch).contains(entry)) {
              batch.remove(branch, entry.id);
            }
          }
          w.commit();
        },
        refresh: false,
        onFailure: (message) {
          if (mounted) setState(() => countError = message);
        },
      );
      if (!mounted || !ok) return;
      setState(() {
        expanded = false;
        countError = null;
      });
      notify(
        t(
          'Count #$report sent for approval.',
          '#$report тооллогыг батлуулахаар илгээлээ.',
        ),
      );
    } on StateError catch (e) {
      if (mounted) setState(() => countError = e.message);
    }
  }

  Future<void> history() {
    if (w.connected) {
      if (w.remote == null) return Future.value();
      return showDialog<void>(
        context: context,
        builder: (_) => _ServerCountHistory(w),
      );
    }
    final records = w.counts.history(w.branch);
    return showDialog<void>(
      context: context,
      builder: (_) => _Sheet(
        title: t('Count history', 'Тооллогын түүх'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            label(w.branchName, color: indigo, weight: FontWeight.w700),
            if (records.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 20),
                child: Text(
                  t(
                    'Approved and rejected requests will appear here.',
                    'Зөвшөөрсөн болон татгалзсан хүсэлт энд харагдана.',
                  ),
                ),
              ),
            for (final r in records)
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: Text(
                  '${r.id}  ·  ${r.approved! ? t("Approved", "Баталсан") : t("Rejected", "Татгалзсан")}',
                  style: txt(14, FontWeight.w700, r.approved! ? teal : red),
                ),
                subtitle: Text(
                  '${stamp(r.reviewed!)}  ·  ${r.entries.length} ${t("lots", "цуврал")}',
                  style: txt(12, FontWeight.w500, muted),
                ),
                children: [
                  label(
                    '${t("Submitted", "Илгээсэн")}  ${stamp(r.submitted)}',
                    size: 12,
                    color: muted,
                  ),
                  for (final e in r.entries) countLine(e),
                  gap(10),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget batchPanel() {
    final request = pending;
    final lines = request?.entries ?? draft;
    final unfinished = w.drafts.entries
        .where((e) => e.key.startsWith('count:${w.branch.name}:'))
        .toList();
    final diff = lines.where((e) => e.delta != 0 || e.shelfChanged).length;
    final title = request == null
        ? t('Draft count', 'Тооллогын ноорог')
        : '${request.id}  ·  ${t("Awaiting approval", "Зөвшөөрөл хүлээж байна")}';
    return Panel(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 4,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              label(
                title,
                weight: FontWeight.w700,
                size: 16,
                color: request == null ? ink : indigo,
                lines: 2,
              ),
              TextButton.icon(
                key: const ValueKey('count-history'),
                onPressed: history,
                icon: const Icon(Icons.history_rounded, size: 18),
                label: Text(t('Count history', 'Тооллогын түүх')),
              ),
            ],
          ),
          Text(
            [
              w.branchName,
              if (request != null) stamp(request.submitted),
              '${lines.length} ${t("lots", "цуврал")}',
              '$diff ${t("differences", "зөрүү")}',
            ].join('  ·  '),
            style: txt(13, FontWeight.w600, muted),
          ),
          gap(6),
          Text(
            request == null
                ? t(
                    'When counting is complete, submit all lots for approval. Stock stays unchanged until approval.',
                    'Тоолж дуусаад бүх цувралыг батлуулахаар илгээнэ үү. Зөвшөөрсний дараа үлдэгдэл шинэчлэгдэнэ.',
                  )
                : t(
                    'Approve to update all listed lots. Reject to return the count for correction.',
                    'Зөвшөөрвөл бүх мөрийн үлдэгдэл шинэчлэгдэнэ. Татгалзвал засахаар ноорогт буцна.',
                  ),
            style: txt(13, FontWeight.w400, muted),
          ),
          if (unfinished.isNotEmpty)
            Text(
              t(
                'Finish or discard the open entries before sending.',
                'Дуусаагүй мөрүүдийг хадгалах эсвэл устгасны дараа илгээнэ үү.',
              ),
              style: txt(13, FontWeight.w600, red),
            ),
          for (final d in unfinished)
            Row(
              children: [
                Expanded(
                  child: TextButton.icon(
                    key: ValueKey('resume-${d.key}'),
                    onPressed: () => editEntry(
                      d.value['variant'],
                      d.value['item'],
                      d.value['entry'],
                    ),
                    icon: const Icon(Icons.edit_note_rounded),
                    label: Text(
                      '${t("Resume", "Үргэлжлүүлэх")} · ${d.value["ref"]}',
                    ),
                  ),
                ),
                IconButton(
                  key: ValueKey('discard-${d.key}'),
                  tooltip: t(
                    'Discard unfinished entry',
                    'Дуусаагүй мөрийг устгах',
                  ),
                  icon: const Icon(Icons.close_rounded, size: 18),
                  onPressed: () {
                    w.saveDraft(d.key, null);
                    setState(() => countError = null);
                    w.commit();
                  },
                ),
              ],
            ),
          for (final e in lines.take(expanded ? lines.length : 3))
            countLine(e, editable: request == null),
          if (lines.length > 3)
            TextButton(
              onPressed: () => setState(() => expanded = !expanded),
              child: Text(
                expanded
                    ? t('Show less', 'Хураах')
                    : t(
                        'Review all ${lines.length} lots',
                        'Бүх ${lines.length} цувралыг харах',
                      ),
              ),
            ),
          if (countError != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(countError!, style: txt(13, FontWeight.w600, red)),
            ),
          if (lines.isNotEmpty) ...[
            gap(12),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 8,
              children: [
                if (request == null)
                  FilledButton.icon(
                    key: const ValueKey('submit-count'),
                    icon: const Icon(Icons.send_outlined, size: 18),
                    onPressed: unfinished.isNotEmpty
                        ? null
                        : w.connected
                        ? submitOnline
                        : () => act(
                            w.counts.submit,
                            t(
                              'Count sent for approval.',
                              'Тооллогыг батлуулахаар илгээлээ.',
                            ),
                          ),
                    label: Text(
                      t('Request approval', 'Батлуулах хүсэлт илгээх'),
                    ),
                  )
                else ...[
                  OutlinedButton(
                    key: const ValueKey('reject-count'),
                    onPressed: () => act(
                      w.counts.reject,
                      t('Returned to draft.', 'Ноорогт буцаалаа.'),
                    ),
                    child: Text(t('Reject', 'Татгалзах')),
                  ),
                  FilledButton.icon(
                    key: const ValueKey('approve-count'),
                    icon: const Icon(Icons.check_rounded, size: 18),
                    onPressed: () => act(
                      w.counts.approve,
                      t(
                        'Count approved. Stock updated.',
                        'Тооллогыг баталж үлдэгдлийг шинэчиллээ.',
                      ),
                    ),
                    label: Text(t('Approve count', 'Тооллого батлах')),
                  ),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }

  String filterTitle(_CountFilter f) => switch (f) {
    _CountFilter.all => t('All', 'Бүгд'),
    _CountFilter.unchecked => t('Not counted', 'Тоолоогүй'),
    _CountFilter.variance => t('Differences', 'Зөрүүтэй'),
    _CountFilter.unplaced => t('No shelf yet', 'Тавиургүй'),
  };
  String warehouse(Item i) {
    final source = w.remote;
    if (w.connected && source != null) {
      final warehouseId = source.warehouseIdForItem(i);
      if (warehouseId.isNotEmpty) return source.warehouseLabel(warehouseId);
    }
    final name = w.locations.warehouseFor(w.branch, i.shelf);
    return name == Locations.main
        ? t('Main warehouse', 'Үндсэн агуулах')
        : name;
  }

  @override
  Widget build(BuildContext context) {
    final current = {
      for (final e in pending?.entries ?? draft)
        if (e.itemId != null) e.itemId!: e,
    };
    final totals = <String, _LotTotals>{};
    for (final m in w.log) {
      (totals[m.itemId] ??= _LotTotals()).observe(m);
    }
    final lots = <String, List<Item>>{};
    for (final i in w.items) {
      (lots[i.spec.id] ??= []).add(i);
    }
    final terms = search.text.toLowerCase().trim().split(RegExp(r'\s+'));
    bool contains(String s) => terms.every(s.toLowerCase().contains);
    final rows = <(Variant, List<Item>)>[];
    for (final v in w.book.variants) {
      if (brand.isNotEmpty && !sameBrand(v.product.manufacturer, brand)) {
        continue;
      }
      final items = lots[v.id] ?? [];
      final common = [
        v.ref,
        v.barcode,
        v.product.name,
        v.product.mongolianName,
        v.label,
        v.product.manufacturer,
        v.product.code,
        v.size,
        v.weight,
        v.color,
        v.unit,
      ].join(' ');
      if (items.isEmpty) {
        if (w.connected) continue;
        if (filter != _CountFilter.variance && contains(common)) {
          rows.add((v, []));
        }
        continue;
      }
      final list = items.where((i) {
        if (!contains(
          '$common ${i.shelf} ${current[i.id]?.shelf ?? ''} ${i.lot} ${date(i.expiry)} ${warehouse(i)}',
        )) {
          return false;
        }
        final last = totals[i.id]?.last;
        return switch (filter) {
          _CountFilter.all => true,
          _CountFilter.unchecked => !current.containsKey(i.id),
          _CountFilter.variance =>
            (current[i.id]?.delta ?? last?.delta ?? 0) != 0 ||
                current[i.id]?.shelfChanged == true,
          _CountFilter.unplaced => w.connected && i.shelf.isEmpty,
        };
      }).toList();
      if (list.isNotEmpty) rows.add((v, list));
    }
    if (recent != null) {
      final idx = rows.indexWhere((r) => r.$2.any((i) => i.id == recent));
      if (idx > 0) rows.insert(0, rows.removeAt(idx));
    }
    return LayoutBuilder(
      builder: (c, b) {
        final compact = b.maxWidth < 700;
        final brandField = SizedBox(
          width: compact ? b.maxWidth : 235,
          child: _CatalogPicker(
            key: const ValueKey('count-brand'),
            id: 'count-brand',
            title: t('Brand', 'Брэнд'),
            hint: t('All brands', 'Бүх брэнд'),
            value: brand,
            mn: w.mn,
            options: w.choices('manufacturer'),
            allowCustom: false,
            onChoose: (value) => setState(() {
              brand = value;
              limit = 24;
              recent = null;
            }),
          ),
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              runSpacing: 10,
              spacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                label(
                  t('Stock count', 'Тооллого'),
                  size: 27,
                  weight: FontWeight.w800,
                ),
                if (w.connected)
                  FilledButton.icon(
                    key: const ValueKey('count-register-product'),
                    onPressed: w.remote == null || w.sending || w.onlineBusy
                        ? null
                        : registerMissing,
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: Text(t('Register product', 'Бараа бүртгэх')),
                  ),
                FilledButton.icon(
                  key: const ValueKey('product-request'),
                  onPressed: request,
                  icon: const Icon(Icons.add_a_photo_outlined, size: 18),
                  label: Text(
                    w.drafts.containsKey(requestKey)
                        ? t('Resume request', 'Хүсэлт үргэлжлүүлэх')
                        : t('Request product', 'Барааны хүсэлт'),
                  ),
                ),
              ],
            ),
            gap(8),
            Text(
              w.connected
                  ? w.inboxShared
                        ? t(
                            'Register missing products here. Receive each lot before counting it. Photo requests are shared with your branch.',
                            'Бүртгэлгүй барааг энд нэмээд цувралыг орлогод авсны дараа тоолно. Зургийн хүсэлт салбарын бүх төхөөрөмжид харагдана.',
                          )
                        : t(
                            'Register missing products here. Receive each lot before counting it. Photo requests are saved on this device.',
                            'Бүртгэлгүй барааг энд нэмээд цувралыг орлогод авсны дараа тоолно. Зургийн хүсэлт энэ төхөөрөмжид хадгалагдана.',
                          )
                  : t(
                      'Count each lot on its shelf. If a product is missing, send a photo for registration.',
                      'Цуврал бүрийг тавиураар нь тоолно. Бүртгэлгүй барааны зургийг хүсэлтээр илгээнэ үү.',
                    ),
              style: txt(13, FontWeight.w400, muted),
            ),
            gap(14),
            batchPanel(),
            gap(14),
            if (pending == null) ...[
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  if (compact) brandField,
                  SizedBox(
                    width: compact ? b.maxWidth : b.maxWidth - 247,
                    child: TextField(
                      key: const ValueKey('count-search'),
                      controller: search,
                      onChanged: (_) => setState(() {
                        limit = 24;
                        recent = null;
                      }),
                      onSubmitted: (s) {
                        if (s.trim().isNotEmpty &&
                            rows.length == 1 &&
                            rows.single.$2.length <= 1) {
                          open(rows.single.$1, rows.single.$2.firstOrNull);
                        }
                      },
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search_rounded),
                        hintText: t(
                          'Product, barcode, lot or shelf',
                          'Бараа, баркод, цуврал, тавиур',
                        ),
                        suffixIcon: search.text.isEmpty
                            ? null
                            : IconButton(
                                onPressed: () => setState(search.clear),
                                icon: const Icon(Icons.close_rounded),
                              ),
                      ),
                    ),
                  ),
                  if (!compact) brandField,
                ],
              ),
              gap(10),
              Wrap(
                spacing: 7,
                runSpacing: 3,
                children: [
                  for (final f in _CountFilter.values)
                    ChoiceChip(
                      label: Text(filterTitle(f)),
                      selected: filter == f,
                      showCheckmark: false,
                      selectedColor: soft,
                      backgroundColor: white,
                      labelStyle: txt(
                        13,
                        FontWeight.w600,
                        f == filter ? indigo : muted,
                      ),
                      onSelected: (_) => setState(() {
                        filter = f;
                        limit = 24;
                      }),
                    ),
                ],
              ),
              gap(10),
              if (rows.isEmpty)
                Panel(
                  Column(
                    children: [
                      label(
                        t('No matching products', 'Бараа олдсонгүй'),
                        weight: FontWeight.w700,
                      ),
                      gap(6),
                      TextButton(
                        onPressed: () => setState(() {
                          search.clear();
                          brand = '';
                          recent = null;
                          limit = 24;
                          filter = _CountFilter.all;
                        }),
                        child: Text(t('Clear filters', 'Шүүлтүүр арилгах')),
                      ),
                    ],
                  ),
                ),
              for (final (v, items) in rows.take(limit)) ...[
                Panel(
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
                        child: Row(
                          children: [
                            if (!compact) ...[
                              items.isNotEmpty
                                  ? itemIcon(items.first)
                                  : v.photos.isNotEmpty
                                  ? _Photo(v.photos.first, size: 38)
                                  : tileIcon(
                                      Icons.inventory_2_outlined,
                                      indigo,
                                    ),
                              gap(12),
                            ],
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  label(
                                    v.product.name,
                                    weight: FontWeight.w700,
                                    size: 15,
                                    lines: 2,
                                  ),
                                  gap(4),
                                  label(
                                    [
                                      v.ref,
                                      v.label,
                                    ].where((s) => s.isNotEmpty).join('  ·  '),
                                    color: indigo,
                                    size: 13,
                                    lines: 3,
                                  ),
                                ],
                              ),
                            ),
                            if (!w.connected) ...[
                              gap(8),
                              TextButton.icon(
                                key: ValueKey('count-new-${v.id}'),
                                onPressed: () => open(v),
                                icon: const Icon(Icons.add, size: 18),
                                label: Text(
                                  compact
                                      ? t('Lot', 'Цуврал')
                                      : t(
                                          'New lot / shelf',
                                          'Цуврал / тавиур нэмэх',
                                        ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      if (items.isEmpty)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                          child: label(
                            t(
                              'No shelf at ${w.branchName} yet.',
                              '${w.branchName} салбарт тавиур сонгоогүй.',
                            ),
                            size: 13,
                            color: muted,
                            lines: 2,
                          ),
                        ),
                      for (final i in items) ...[
                        const Divider(height: 1, color: line),
                        lotRow(i, totals[i.id] ?? _LotTotals(), compact),
                      ],
                    ],
                  ),
                  pad: 0,
                ),
                gap(11),
              ],
              if (rows.length > limit)
                TextButton(
                  onPressed: () => setState(() => limit += 24),
                  child: Text(t('Show more', 'Цааш үзэх')),
                ),
            ],
          ],
        );
      },
    );
  }

  Widget lotRow(Item i, _LotTotals totals, bool compact) {
    final last = totals.last;
    final staged = draft.where((e) => e.itemId == i.id).firstOrNull;
    final where = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        label(
          '${warehouse(i)}  ·  ${staged == null ? shelfLabel(i.shelf) : shelfChange(staged)}',
          weight: FontWeight.w700,
          lines: 2,
          size: 13,
        ),
        gap(4),
        label(
          'LOT ${i.lot.isEmpty ? "—" : i.lot}  ·  ${t("Exp.", "Хугацаа")} ${date(i.expiry)}',
          size: 12,
          lines: 2,
          color: expired(i)
              ? red
              : soon(i)
              ? amber
              : muted,
        ),
        if (staged != null) ...[
          gap(4),
          label(
            '${t("Draft", "Ноорог")}  ·  ${nf.format(staged.quantity)} (${qtySigned(staged.delta)})',
            color: indigo,
            size: 13,
            weight: FontWeight.w700,
          ),
        ],
        if (last != null) ...[
          gap(4),
          label(
            t(
              'Counted ${nf.format(last.after)} on ${date(last.time)}',
              '${date(last.time)}  ·  Тоолсон ${nf.format(last.after)}',
            ),
            size: 12,
            color: muted,
            lines: 2,
          ),
        ],
      ],
    );
    final metrics = Row(
      children: [
        if (!w.connected)
          Expanded(
            child: pair(t('Received', 'Орлого'), nf.format(totals.received)),
          ),
        Expanded(child: pair(t('On hand', 'Үлдэгдэл'), nf.format(i.qty))),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              label(t('Last diff.', 'Сүүлчийн зөрүү'), size: 12, color: muted),
              gap(4),
              label(
                last == null ? '—' : qtySigned(last.delta),
                color: last == null
                    ? muted
                    : last.delta == 0
                    ? teal
                    : last.delta < 0
                    ? red
                    : amber,
                weight: FontWeight.w700,
              ),
            ],
          ),
        ),
      ],
    );
    final actions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: t('Barcode', 'Баркод'),
          onPressed: () => showBarcodeLabel(context, w, i.spec, item: i),
          icon: const Icon(Icons.qr_code_rounded, size: 20, color: muted),
        ),
        OutlinedButton(
          key: ValueKey('count-item-${i.id}'),
          onPressed: () => open(i.spec, i),
          child: Text(
            staged == null ? t('Count', 'Тоолох') : t('Edit', 'Засах'),
          ),
        ),
      ],
    );
    return Material(
      color: i.id == recent ? soft : white,
      child: InkWell(
        onTap: () => open(i.spec, i),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
          child: compact
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    where,
                    gap(12),
                    metrics,
                    gap(9),
                    Align(alignment: Alignment.centerRight, child: actions),
                  ],
                )
              : Row(
                  children: [
                    Expanded(flex: 5, child: where),
                    gap(10),
                    Expanded(flex: 6, child: metrics),
                    gap(5),
                    actions,
                  ],
                ),
        ),
      ),
    );
  }
}

class _ServerCountHistory extends StatefulWidget {
  const _ServerCountHistory(this.w);
  final Workspace w;
  @override
  State<_ServerCountHistory> createState() => _ServerCountHistoryState();
}

class _ServerCountHistoryState extends State<_ServerCountHistory> {
  Workspace get w => widget.w;
  late final source = w.remote!;
  late final owner = w.session!;
  late final branchName = w.branchName;
  String t(String en, String mn) => w.t(en, mn);
  CountAccess get access => CountAccess.fromUser(owner.access);
  bool get active =>
      w.session == owner &&
      w.branch == source.branch &&
      w.remote?.scope == source.scope;
  bool review = false, busy = true;
  String? error;
  WarehouseApiRow? report;
  List<WarehouseApiRow> rows = [];
  int generation = 0;

  @override
  void initState() {
    super.initState();
    unawaited(load());
  }

  Future<void> load({bool? queue, WarehouseApiRow? detail}) async {
    if (!active) return;
    final version = ++generation;
    setState(() {
      busy = true;
      error = null;
      rows = [];
      review = queue ?? review;
      report = detail;
    });
    try {
      final id = detail?['id']?.toString();
      if (detail != null && (id == null || id.isEmpty)) {
        throw const FormatException();
      }
      final result = review && access != CountAccess.none
          ? await source.api.reviewCounts(source.scope, id: id)
          : await source.api.counts(source.scope, id: id);
      if (!mounted || generation != version || !active) return;
      if (detail != null && review) {
        final total = int.tryParse('${detail['n']}');
        if (result.isEmpty ||
            total == null ||
            total != result.length ||
            result.any((row) {
              final expected = num.tryParse('${row['expected']}'),
                  counted = num.tryParse('${row['counted']}');
              return expected == null ||
                  !expected.isFinite ||
                  counted == null ||
                  !counted.isFinite;
            })) {
          throw WarehouseApiException(
            'Incomplete count report. Refresh before reviewing.',
            'Тооллогын тайлан дутуу байна. Шинэчилж шалгана уу.',
          );
        }
      }
      setState(() {
        busy = false;
        rows = result;
      });
    } on InvoiceSignInExpired {
      if (mounted && active) {
        Navigator.pop(context);
        w.signOut();
      }
    } catch (e) {
      if (mounted && generation == version && active) {
        setState(() {
          busy = false;
          error = e is WarehouseApiException
              ? e.message(w.mn)
              : t(
                  'Could not read count history.',
                  'Тооллогын түүхийг уншиж чадсангүй.',
                );
        });
      }
    }
  }

  String status(Object? value) => switch (value) {
    'approved' => t('Approved', 'Баталсан'),
    'rejected' => t('Rejected', 'Татгалзсан'),
    'pending' => t('Awaiting approval', 'Зөвшөөрөл хүлээж байна'),
    _ => value?.toString() ?? '',
  };
  String summary(Iterable<Object?> fields) => fields
      .where((v) => v != null && v.toString().trim().isNotEmpty)
      .join(' · ');
  bool get canDecide =>
      active &&
      review &&
      access == CountAccess.decide &&
      report?['status'] == 'pending' &&
      !busy &&
      error == null &&
      rows.isNotEmpty;

  Future<void> decide(bool approve) async {
    if (!canDecide) return;
    final id = report!['id'].toString();
    var reason = '';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          scrollable: true,
          title: Text('$branchName · #$id'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                approve
                    ? t(
                        'Approve ${rows.length} count lines and update stock?',
                        '${rows.length} мөрийн тооллогыг баталж үлдэгдэл шинэчлэх үү?',
                      )
                    : t(
                        'Reject this count? Stock will stay unchanged.',
                        'Тооллогоос татгалзах уу? Үлдэгдэл өөрчлөгдөхгүй.',
                      ),
              ),
              gap(12),
              TextField(
                key: const ValueKey('count-review-reason'),
                maxLines: 2,
                decoration: InputDecoration(
                  labelText: approve
                      ? t('Note (optional)', 'Тайлбар (заавал биш)')
                      : t('Reason for rejection', 'Татгалзах шалтгаан'),
                ),
                onChanged: (value) => update(() => reason = value.trim()),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(t('Cancel', 'Цуцлах')),
            ),
            FilledButton(
              key: const ValueKey('confirm-count-decision'),
              onPressed: approve || reason.isNotEmpty
                  ? () => Navigator.pop(ctx, true)
                  : null,
              child: Text(
                approve
                    ? t('Approve and update', 'Баталж шинэчлэх')
                    : t('Reject count', 'Татгалзах'),
              ),
            ),
          ],
        ),
      ),
    );
    if (!mounted ||
        ok != true ||
        !canDecide ||
        report?['id'].toString() != id) {
      return;
    }
    final saved = await _saveToServer(context, w, (api, scope) async {
      if (!canDecide || scope != source.scope) {
        throw StateError('Count access changed.');
      }
      await api.decideCount(scope, id, approve: approve, reason: reason);
    }, refresh: approve);
    if (!mounted) return;
    if (saved) {
      Navigator.pop(context);
    } else if (active) {
      // An ambiguous write must be checked against the server before retrying.
      await load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final selected = report;
    return _Sheet(
      title: t('Count history', 'Тооллогын түүх'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          label(branchName, color: indigo, weight: FontWeight.w700),
          gap(10),
          if (selected == null)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                ChoiceChip(
                  key: const ValueKey('count-mine'),
                  label: Text(t('My counts', 'Миний тооллого')),
                  selected: !review,
                  onSelected: (_) => load(queue: false),
                ),
                if (access != CountAccess.none)
                  ChoiceChip(
                    key: const ValueKey('count-reviews'),
                    label: Text(t('Review counts', 'Тооллого хянах')),
                    selected: review,
                    onSelected: (_) => load(queue: true),
                  ),
                IconButton(
                  tooltip: t('Refresh', 'Шинэчлэх'),
                  icon: const Icon(Icons.refresh_rounded),
                  onPressed: busy ? null : () => load(),
                ),
              ],
            )
          else ...[
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                icon: const Icon(Icons.arrow_back_rounded),
                onPressed: () => load(),
                label: Text(t('All reports', 'Бүх тайлан')),
              ),
            ),
            Text(
              summary([
                '#${selected['id']}',
                status(selected['status']),
                selected['author'],
                selected['saved'],
              ]),
              style: txt(14, FontWeight.w700, ink),
            ),
            if (selected['reason'] != null)
              Text(summary([selected['reviewer'], selected['reason']])),
          ],
          gap(12),
          if (busy)
            const LinearProgressIndicator()
          else if (error != null) ...[
            Text(error!, style: txt(13, FontWeight.w500, red)),
            TextButton(
              onPressed: () => load(detail: selected),
              child: Text(t('Retry', 'Дахин оролдох')),
            ),
          ] else if (rows.isEmpty)
            Text(t('No count reports yet.', 'Тооллогын тайлан алга.'))
          else if (selected == null)
            for (final row in rows)
              ListTile(
                key: ValueKey('count-report-${row['id']}'),
                contentPadding: EdgeInsets.zero,
                title: Text(
                  summary([
                    '#${row['id']}',
                    status(row['status']),
                    row['author'],
                  ]),
                ),
                subtitle: Text(
                  summary([
                    row['saved'],
                    if (row['n'] != null) '${row['n']} ${t('lines', 'мөр')}',
                  ]),
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: row['id'] == null ? null : () => load(detail: row),
              )
          else ...[
            for (final row in rows)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  summary([
                    row['product'] ?? row['product_name'] ?? row['stock_id'],
                    row['detail'],
                    row['batch_number'],
                    row['location_code'],
                  ]),
                ),
                subtitle: Text(
                  summary([
                    '${t('On hand', 'Үлдэгдэл')} ${row['expected'] ?? '—'} → ${t('Counted', 'Тоолсон')} ${row['counted'] ?? '—'}',
                    if (row['delta'] != null) 'Δ ${row['delta']}',
                    if (row['placements'] is List)
                      for (final p
                          in (row['placements'] as List).whereType<Map>())
                        '\n${p['code'] ?? t("Unassigned", "Оноогоогүй")}  ${p['expected']} → ${p['counted']} ${p['note'] ?? ""}',
                    row['expiration_date'],
                    row['at'],
                  ]),
                ),
              ),
            if (canDecide)
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 10,
                runSpacing: 8,
                children: [
                  OutlinedButton(
                    key: const ValueKey('reject-count'),
                    onPressed: () => decide(false),
                    child: Text(t('Reject', 'Татгалзах')),
                  ),
                  FilledButton(
                    key: const ValueKey('approve-count'),
                    onPressed: () => decide(true),
                    child: Text(t('Approve count', 'Тооллого батлах')),
                  ),
                ],
              ),
          ],
        ],
      ),
    );
  }
}

class _CountDialog extends StatefulWidget {
  const _CountDialog({
    required this.w,
    required this.spec,
    required this.item,
    required this.totals,
    required this.entry,
  });
  final CountEntry? entry;
  final Workspace w;
  final Variant spec;
  final Item? item;
  final _LotTotals totals;
  @override
  State<_CountDialog> createState() => _CountDialogState();
}

class _CountDialogState extends State<_CountDialog> {
  Workspace get w => widget.w;
  String t(String en, String mn) => w.t(en, mn);
  Item? get item => widget.item;
  late final int recorded, previousMinimum, movements;
  late final String? previousShelf, previousLocationId;
  late final List<CatalogOption> shelfOptions;
  bool get fresh => item == null;
  late final String generated = w.book.nextLot(w.counts.reservedLots);
  late final String formKey;
  late final Branch branch;
  late final TextEditingController minimum;
  final lot = TextEditingController(),
      expiry = TextEditingController(),
      unitCost = TextEditingController(),
      amount = TextEditingController();
  String shelf = '', note = '';
  String? error;
  int? get counted => int.tryParse(amount.text);
  String get lotCode => lot.text.trim().isEmpty ? generated : lot.text.trim();
  @override
  void initState() {
    super.initState();
    branch = w.branch;
    final entry = widget.entry;
    formKey =
        'count:${branch.name}:${entry?.id ?? item?.id ?? "new-${widget.spec.id}"}';
    recorded = item?.qty ?? 0;
    previousMinimum = item?.minimum ?? 0;
    previousShelf = item?.shelf;
    final source = w.connected ? w.remote : null;
    previousLocationId = item == null ? null : source?.locationIdForItem(item!);
    shelfOptions = [
      if (previousShelf == '')
        const CatalogOption('', en: 'Unassigned', mn: 'Оноогоогүй'),
      for (final s in w.shelves)
        if (!w.connected ||
            s == previousShelf ||
            (source != null &&
                item != null &&
                _countShelfAllowed(source, item!, s)))
          CatalogOption(s, aliases: w.locations.warehouseFor(branch, s)),
    ];
    movements = item == null
        ? 0
        : w.log.where((m) => m.itemId == item!.id).length;
    final data = w.drafts[formKey];
    final savedShelf = data?['shelf'] ?? entry?.shelf ?? previousShelf ?? '';
    final savedSource = data == null
        ? entry?.previousLocationId
        : data['previousLocationId'];
    final savedDestination = data == null
        ? entry?.destinationLocationId
        : data['destinationLocationId'];
    final changed =
        !fresh &&
        ((savedSource != null && savedSource != previousLocationId) ||
            (savedDestination != null &&
                savedDestination != source?.locationId(savedShelf)) ||
            (entry != null &&
                (recorded != entry.before ||
                    previousShelf != entry.previousShelf ||
                    movements != entry.movements ||
                    previousMinimum != entry.previousMinimum)) ||
            (data != null &&
                (data['before'] != recorded ||
                    (data['previousShelf'] ?? data['shelf']) != previousShelf ||
                    data['movements'] != movements ||
                    data['previousMinimum'] != previousMinimum)));
    minimum = TextEditingController(
      text: changed
          ? previousMinimum.toString()
          : data?['minimum'] ??
                entry?.minimum.toString() ??
                item?.minimum.toString() ??
                '',
    );
    shelf = changed ? previousShelf! : savedShelf;
    lot.text = data?['lot'] ?? entry?.lot ?? '';
    expiry.text =
        data?['expiry'] ?? (entry?.expiry == null ? '' : date(entry!.expiry));
    // Older count drafts stored a linked net/gross pair. Stock uses net cost.
    final legacyGross = int.tryParse(data?['gross'] ?? '');
    unitCost.text =
        data?['cost'] ??
        data?['net'] ??
        (legacyGross == null
            ? entry?.price.toString() ?? ''
            : withoutVat(legacyGross).toString());
    amount.text = changed
        ? ''
        : data?['amount'] ?? entry?.quantity.toString() ?? '';
    note = data?['note'] ?? entry?.note ?? '';
    if (changed) {
      error = t(
        'Stock changed. Recount this lot.',
        'Үлдэгдэл өөрчлөгдсөн. Энэ цувралыг дахин тоолно уу.',
      );
    }
  }

  void remember() {
    w.saveDraft(formKey, {
      'item': item?.id,
      'variant': widget.spec.id,
      'ref': widget.spec.ref,
      'entry': widget.entry?.id,
      'minimum': minimum.text,
      'shelf': shelf,
      'previousShelf': previousShelf,
      'previousLocationId': previousLocationId,
      'destinationLocationId': w.remote?.locationId(shelf),
      'lot': lot.text,
      'expiry': expiry.text,
      'cost': unitCost.text,
      'amount': amount.text,
      'note': note,
      'before': recorded,
      'movements': movements,
      'previousMinimum': previousMinimum,
    });
  }

  @override
  void dispose() {
    for (final c in [minimum, lot, expiry, unitCost, amount]) {
      c.dispose();
    }
    super.dispose();
  }

  void showError(String en, String mn) => setState(() => error = t(en, mn));

  void save() {
    final quantity = counted;
    final price = int.tryParse(unitCost.text.isEmpty ? '0' : unitCost.text);
    final low = int.tryParse(minimum.text.isEmpty ? '0' : minimum.text);
    if (quantity == null || quantity < 0 || quantity > StockBook.maxQuantity) {
      showError(
        'Enter the quantity you counted, including zero.',
        'Тоолсон тоогоо оруулна уу. Хоосон бол 0 гэж оруулна.',
      );
      return;
    }
    if (low == null ||
        low < 0 ||
        low > StockBook.maxQuantity ||
        price == null ||
        price < 0 ||
        price > StockBook.maxPrice) {
      showError(
        'Check unit cost and minimum quantity.',
        'Нэгжийн өртөг, доод хэмжээг шалгана уу.',
      );
      return;
    }
    if (w.branch != branch || !w.book.variants.contains(widget.spec)) {
      showError(
        'Stock has changed. Reopen the count.',
        'Үлдэгдэл өөрчлөгдсөн тул тооллогыг дахин нээнэ үү.',
      );
      return;
    }
    try {
      DateTime? day = item?.expiry;
      int cost = item?.price ?? price;
      if (fresh) {
        if (shelf.isEmpty) {
          showError('Choose a shelf.', 'Тавиур сонгоно уу.');
          return;
        }
        final code = lotCode;
        final known = w.items.where(
          (i) => i.spec == widget.spec && Locations.same(i.lot, code),
        );
        if (known.any((i) => Locations.same(i.shelf, shelf))) {
          showError(
            'This lot is already on $shelf. Count its existing row.',
            'Энэ цуврал $shelf дээр бүртгэлтэй. Бүртгэлтэй мөрийг тоолно уу.',
          );
          return;
        }
        final printed = expiry.text.trim();
        final sameLot = w.counts
            .draft(branch)
            .where(
              (e) =>
                  e.id != widget.entry?.id &&
                  e.variantId == widget.spec.id &&
                  Locations.same(e.lot, code),
            )
            .firstOrNull;
        day = printed.isEmpty
            ? known.firstOrNull?.expiry ?? sameLot?.expiry
            : expiryDay(printed);
        if (printed.isNotEmpty && day == null) {
          showError(
            'Use a valid expiry date in YYYY-MM-DD format.',
            'Дуусах хугацааг YYYY-MM-DD хэлбэрээр зөв оруулна уу.',
          );
          return;
        }
        if (known.any((i) => i.expiry != day)) {
          showError(
            'The expiry differs from this lot on another shelf. Check the printed dates.',
            'Энэ цувралын хугацаа өөр тавиурын бүртгэлтэй зөрж байна.',
          );
          return;
        }
        if (unitCost.text.isEmpty) {
          cost = known.firstOrNull?.price ?? sameLot?.price ?? 0;
        }
      }
      final now = DateTime.now();
      final entry = CountEntry(
        id: widget.entry?.id ?? item?.id ?? 'new-${now.microsecondsSinceEpoch}',
        variantId: widget.spec.id,
        itemId: item?.id,
        name: [
          widget.spec.product.name,
          widget.spec.label,
        ].where((v) => v.isNotEmpty).join(' · '),
        ref: widget.spec.ref,
        shelf: shelf,
        previousShelf: previousShelf,
        previousLocationId: previousLocationId,
        destinationLocationId: w.remote?.locationId(shelf),
        lot: item?.lot ?? lotCode,
        expiry: day,
        price: cost,
        minimum: low,
        previousMinimum: previousMinimum,
        before: recorded,
        movements: movements,
        quantity: quantity,
        note: note.trim(),
        time: now,
      );
      w.counts.stage(w, entry);
      w.saveDraft(formKey, null);
      w.commit();
      Navigator.pop(context, entry);
    } on StateError catch (e) {
      setState(() => error = e.message);
    } on ArgumentError {
      showError(
        'Review this shelf, lot and quantities.',
        'Тавиур, цуврал болон тоогоо шалгана уу.',
      );
    }
  }

  Widget field(
    String id,
    String title,
    TextEditingController controller, {
    bool numeric = false,
    String? hint,
    String? suffixText,
    int digits = 6,
    Widget? suffix,
  }) => TextField(
    key: ValueKey(id),
    controller: controller,
    style: txt(14),
    autofocus: id == 'amount' && !fresh,
    keyboardType: numeric ? TextInputType.number : TextInputType.text,
    textInputAction: TextInputAction.next,
    inputFormatters: numeric
        ? [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(digits),
          ]
        : [],
    decoration: InputDecoration(
      labelText: title,
      hintText: hint,
      suffixText: suffixText,
      contentPadding: const EdgeInsets.symmetric(horizontal: 11, vertical: 15),
      floatingLabelBehavior: hint == null && suffixText == null
          ? FloatingLabelBehavior.auto
          : FloatingLabelBehavior.always,
      suffixIcon: suffix,
    ),
    onChanged: (_) => setState(() {
      error = null;
      remember();
    }),
  );
  Widget group(Widget first, Widget second) => LayoutBuilder(
    builder: (c, b) => b.maxWidth < 330
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [first, gap(13), second],
          )
        : Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: first),
              gap(12),
              Expanded(child: second),
            ],
          ),
  );

  Future<void> chooseDate() async {
    final now = DateUtils.dateOnly(DateTime.now());
    final selected = expiryDay(expiry.text);
    final day = await showDatePicker(
      context: context,
      firstDate: DateTime(1900),
      lastDate: DateTime(2200),
      initialDate:
          selected == null || selected.year < 1900 || selected.year >= 2200
          ? now
          : selected,
    );
    if (mounted && day != null) {
      setState(() {
        expiry.text = date(day);
        remember();
        error = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final v = widget.spec;
    final change = counted == null ? null : counted! - recorded;
    final previous = widget.totals.last;
    final incoming = widget.totals.received;
    return _Sheet(
      title: fresh
          ? t('Count new lot / shelf', 'Шинэ цуврал / тавиур тоолох')
          : t('Stock count', 'Тооллого'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          label(v.product.name, weight: FontWeight.w700, size: 16, lines: 2),
          gap(4),
          label(
            [w.branchName, v.ref, v.label].join('  ·  '),
            color: indigo,
            size: 13,
            lines: 3,
          ),
          gap(15),
          _CatalogPicker(
            key: const ValueKey('count-shelf'),
            id: 'count-shelf',
            title: t('Shelf', 'Тавиур'),
            hint: t('Choose a shelf', 'Тавиур сонгох'),
            options: shelfOptions,
            value: shelf,
            allowCustom: false,
            mn: w.mn,
            onChoose: (s) => setState(() {
              shelf = s;
              remember();
              error = null;
            }),
          ),
          if (!fresh && previousShelf != shelf) ...[
            gap(6),
            Text(
              t(
                'After approval, the counted quantity will be assigned to $shelf.',
                'Баталсны дараа тоолсон үлдэгдлийг $shelf тавиурт онооно.',
              ),
              style: txt(13, FontWeight.w600, indigo),
            ),
          ] else if (w.connected &&
              !shelfOptions.any((s) => s.value != previousShelf)) ...[
            gap(6),
            Text(
              t(
                'No other shelf is available in this warehouse. Check Warehouses and refresh.',
                'Уг агуулахад өөр тавиур алга. Агуулах цэсийг шалгаад шинэчилнэ үү.',
              ),
              style: txt(13, FontWeight.w400, muted),
            ),
          ],
          gap(15),
          if (fresh) ...[
            group(
              field(
                'count-lot',
                t('Lot number', 'Цувралын дугаар'),
                lot,
                hint: generated,
              ),
              field(
                'count-expiry',
                t('Expiry', 'Дуусах хугацаа'),
                expiry,
                hint: 'YYYY-MM-DD',
                suffix: IconButton(
                  onPressed: chooseDate,
                  icon: const Icon(Icons.calendar_today_outlined, size: 17),
                ),
              ),
            ),
            gap(7),
            label(
              t(
                'Leave lot blank to generate $generated.',
                'Цуврал хоосон бол $generated үүснэ.',
              ),
              size: 12,
              color: muted,
              lines: 2,
            ),
            gap(14),
            field(
              'count-cost',
              t('Unit cost', 'Нэгжийн өртөг'),
              unitCost,
              numeric: true,
              digits: 9,
              suffixText: 'MNT',
            ),
            gap(15),
          ] else ...[
            Text(
              [
                '${t("Current shelf", "Одоогийн тавиур")} ${previousShelf!.isEmpty ? t("Unassigned", "Оноогоогүй") : previousShelf!}',
                'LOT ${item!.lot.isEmpty ? "—" : item!.lot}',
                '${t("Expiry", "Дуусах хугацаа")} ${date(item!.expiry)}',
              ].join('  ·  '),
              style: txt(14, FontWeight.w600, expired(item!) ? red : ink),
            ),
            gap(6),
            if (!w.connected)
              Text(
                t(
                  'Received ${nf.format(incoming)} in total. Unit cost ${cash(item!.price)}.',
                  'Нийт орлого ${nf.format(incoming)}. Нэгжийн өртөг ${cash(item!.price)}.',
                ),
                style: txt(13, FontWeight.w400, muted),
              ),
            if (previous != null) ...[
              gap(4),
              label(
                t(
                  'Last count ${date(previous.time)}  ·  ${previous.after} (${qtySigned(previous.delta)})',
                  'Сүүлчийн тооллого ${date(previous.time)}  ·  ${previous.after} (${qtySigned(previous.delta)})',
                ),
                size: 12,
                color: muted,
                lines: 2,
              ),
            ],
            gap(16),
          ],
          if (w.connected)
            field(
              'amount',
              t('Counted quantity', 'Тоолсон тоо'),
              amount,
              numeric: true,
            )
          else
            group(
              field(
                'amount',
                t('Counted quantity', 'Тоолсон тоо'),
                amount,
                numeric: true,
              ),
              field(
                'count-minimum',
                t('Minimum quantity', 'Доод хэмжээ'),
                minimum,
                numeric: true,
                hint: '0',
              ),
            ),
          gap(14),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: paper, borderRadius: radius(12)),
            child: Row(
              children: [
                Expanded(
                  child: pair(
                    t('On hand', 'Үлдэгдэл'),
                    nf.format(recorded),
                    large: true,
                  ),
                ),
                Expanded(
                  child: pair(
                    t('Counted', 'Тоолсон'),
                    counted == null ? '—' : nf.format(counted),
                    large: true,
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      label(t('Difference', 'Зөрүү'), size: 12, color: muted),
                      gap(4),
                      Text(
                        change == null ? '—' : qtySigned(change),
                        key: const ValueKey('count-difference'),
                        style: txt(
                          18,
                          FontWeight.w700,
                          change == null
                              ? muted
                              : change < 0
                              ? red
                              : change > 0
                              ? indigo
                              : teal,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          gap(14),
          if (!w.connected)
            TextFormField(
              key: const ValueKey('count-note'),
              initialValue: note,
              decoration: InputDecoration(
                labelText: t('Note (optional)', 'Тайлбар (заавал биш)'),
              ),
              onChanged: (s) {
                note = s;
                remember();
              },
            ),
          if (error != null) ...[
            gap(10),
            Text(error!, style: txt(13, FontWeight.w500, red)),
          ],
          gap(17),
          FilledButton(
            key: const ValueKey('confirm-operation'),
            onPressed: save,
            child: Text(t('Save to draft', 'Ноорогт хадгалах')),
          ),
        ],
      ),
    );
  }
}
