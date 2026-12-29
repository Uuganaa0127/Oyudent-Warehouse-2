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
  const StockCountPage({
    super.key,
    required this.w,
    this.initialId,
    this.initialVariantId,
  });
  final Workspace w;
  final String? initialId, initialVariantId;
  @override
  State<StockCountPage> createState() => _StockCountState();
}

enum _CountFilter { all, unchecked, variance, unplaced }

/// Received is cumulative (including inbound transfers). The running balance
/// includes outbound movements and corrections, so only compare against that.
class _LotTotals {
  int received = 0;
  Movement? last;
  CountEntry? staged;
  void observe(Movement m) {
    if (m.type == ActionType.count) {
      last ??= m; // StockBook stores movements newest first.
    } else if (m.delta > 0 &&
        (m.type == ActionType.receive || m.type == ActionType.transfer)) {
      received += m.delta;
    }
  }
}

typedef _CountVariant = (Variant, List<Item>);
typedef _CountProduct = (Product, List<_CountVariant>);

Widget _countRows<T>(
  Workspace w,
  String id,
  List<T> rows,
  Widget Function(T) row, {
  Object? resetKey,
}) => WarehousePages<T>(
  key: ValueKey(id),
  w: w,
  id: id,
  rows: rows,
  resetKey: resetKey ?? w.branch,
  builder: (page) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: page.map(row).toList(),
  ),
);

num? _countNet(Workspace w, Variant spec, [Item? item]) => w.connected
    ? w.remote?.netSalePrice(spec, item)
    : item?.lotSaleNet ?? (spec.salePrice > 0 ? spec.salePrice : null);

String _countPrice(Workspace w, Variant spec, [Item? item]) {
  final value = _countNet(w, spec, item);
  final price = value == null ? '—' : '${_invoiceMagnitude(value)} MNT';
  return '${w.t("Sale excl. VAT", "НӨАТ-гүй үнэ")}  $price';
}

class _StockCountState extends State<StockCountPage> {
  Workspace get w => widget.w;
  String t(String en, String mn) => w.t(en, mn);
  final search = TextEditingController();
  _CountFilter filter = _CountFilter.all;
  String brand = '';
  final loadingVariants = <Product>{};
  String? recent;
  @override
  void initState() {
    super.initState();
    if (widget.initialId != null || widget.initialVariantId != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final item = w.items.where((i) => i.id == widget.initialId).firstOrNull;
        if (item != null) {
          open(item.spec, item);
          return;
        }
        final spec = w.book.variants
            .where((v) => v.id == widget.initialVariantId)
            .firstOrNull;
        if (spec == null) return;
        setState(
          () => search.text = spec.ref.isEmpty ? spec.product.name : spec.ref,
        );
        final lots = w.items.where((i) => i.spec == spec).toList();
        if (lots.isEmpty && w.connected) {
          notify(
            t(
              'Receive a lot before counting this variant.',
              'Энэ хувилбарыг тоолохын өмнө цувралыг орлогод авна уу.',
            ),
          );
        } else if (lots.length > 1) {
          chooseLot(spec);
        } else {
          open(spec, lots.firstOrNull);
        }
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

  Future<void> refreshCount() async {
    if (finishing || w.sending || w.onlineBusy) return;
    final owner = w.session, branch = w.branch, site = w.branchIds[branch];
    await w.refreshOnline();
    if (!mounted ||
        w.session != owner ||
        w.branch != branch ||
        w.branchIds[branch] != site ||
        w.onlineBusy ||
        w.onlineError.isNotEmpty ||
        w.remote?.stockAvailable != true) {
      return;
    }
    final source = w.remote!;
    final last = lastInvoice;
    if (last != null &&
        last.awaiting &&
        last.branch == branch &&
        last.batch == w.counts) {
      try {
        final reports = await source.api.counts(source.scope);
        if (!mounted || w.session != owner || w.remote != source) return;
        updateFromReports(reports);
      } on InvoiceSignInExpired {
        if (mounted && w.session == owner) w.signOut();
        return;
      } on Exception {
        if (mounted && w.session == owner && w.remote == source) {
          notify(
            t(
              'Stock refreshed. Could not check the count status.',
              'Үлдэгдлийг шинэчилсэн. Тооллогын төлөв шалгаж чадсангүй.',
            ),
          );
        }
        return;
      }
    }
    _warehouseSuccess(context, t('Stock refreshed.', 'Үлдэгдлийг шинэчиллээ.'));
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
    final request = ProductRequest(
      id: newRecordId(),
      name: name.trim(),
      note: note.trim(),
      branch: branch,
      photos: photos,
      time: DateTime.now(),
    );
    w.requests.insert(0, request);
    w.commit();
    final session = w.session, site = w.branchIds[branch];
    await w.syncInbox();
    if (!mounted ||
        session != w.session ||
        w.branch != branch ||
        site != w.branchIds[branch]) {
      return;
    }
    if (w.connected && !request.sent) {
      notify(
        t(
          'Request saved on this PC. Refresh to retry sending.',
          'Хүсэлт энэ компьютерт хадгалагдлаа. Шинэчилж дахин илгээнэ үү.',
        ),
      );
      return;
    }
    _warehouseSuccess(
      context,
      request.sent
          ? t('Product request sent.', 'Барааны хүсэлтийг илгээлээ.')
          : t(
              'Request saved in Add product for ${w.branchName}.',
              '${w.branchName} салбарын бараа бүртгэлд хүсэлт хадгаллаа.',
            ),
    );
  }

  CountRequest? get pending => w.connected ? null : w.counts.pending(w.branch);
  List<CountEntry> get draft => w.counts.draft(w.branch);
  String? countError;
  bool expanded = false, finishing = false;
  ({
    CountBatches batch,
    Branch branch,
    String? number,
    String status,
    bool awaiting,
  })?
  lastInvoice;

  Future<void> chooseLot(Variant v) async {
    final chosen = await _chooseCountLot(context, w, v);
    if (mounted && chosen != null) await open(v, chosen);
  }

  Future<void> open(
    Variant v, [
    Item? item,
    CountEntry? entry,
    String? lockedShelf,
  ]) async {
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
    // Changing lot must rebuild the entire count form from that balance.
    // Partial edits remain keyed to the original lot and shelf.
    var selected = item;
    final saved = await showDialog<CountEntry>(
      context: context,
      barrierDismissible: false,
      builder: (_) => StatefulBuilder(
        builder: (c, rebuild) {
          final current = selected;
          final totals = _LotTotals();
          final line = current == null
              ? entry
              : draft.where((e) => e.itemId == current.id).firstOrNull;
          if (current != null && lockedShelf == null) {
            for (final m in w.log.where((m) => m.itemId == current.id)) {
              totals.observe(m);
            }
          }
          return _CountDialog(
            key: ObjectKey(current),
            w: w,
            spec: v,
            item: current,
            totals: totals,
            entry: line,
            lockedShelf: lockedShelf,
            onSwitch: current == null || lockedShelf != null
                ? null
                : () async {
                    final next = await _chooseCountLot(
                      c,
                      w,
                      v,
                      current: current,
                    );
                    if (c.mounted &&
                        mounted &&
                        next != null &&
                        next != current) {
                      rebuild(() => selected = next);
                    }
                  },
          );
        },
      ),
    );
    if (!mounted) return;
    setState(() {
      if (saved == null) return;
      countError = null;
      lastInvoice = null;
      filter = _CountFilter.all;
      recent = saved.itemId;
      search.clear();
    });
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

  void act(void Function(Workspace) action, [String? done]) {
    try {
      action(w);
      setState(() {
        countError = null;
        expanded = false;
        recent = null;
        lastInvoice = done == null
            ? null
            : (
                batch: w.counts,
                branch: w.branch,
                number: null,
                status: done,
                awaiting: false,
              );
      });
      w.commit();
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

  Widget countLine(CountEntry e, {bool editable = false}) => _CountInvoiceLine(
    w,
    e,
    edit: !editable ? null : () => editEntry(e.variantId, e.itemId, e.id),
    remove: !editable
        ? null
        : () {
            w.counts.remove(w.branch, e.id);
            w.saveDraft('count:${w.branch.name}:${e.id}', null);
            setState(() => countError = null);
            w.commit();
          },
  );

  bool get hasOpenCount =>
      w.drafts.keys.any((k) => k.startsWith('count:${w.branch.name}:'));

  Future<void> finishCount() async {
    if (finishing || w.sending || hasOpenCount || pending != null) return;
    final batch = w.counts, owner = w.session, branch = w.branch;
    final snapshot = batch.draft(branch);
    if (snapshot.isEmpty) return;
    setState(() => finishing = true);
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (_) => _FinishCount(w, snapshot),
      );
      if (!mounted || confirmed != true) return;
      // A report must contain exactly the branch and rows that were reviewed.
      if (w.session != owner ||
          w.branch != branch ||
          w.counts != batch ||
          hasOpenCount ||
          !listEquals(snapshot, batch.draft(branch))) {
        setState(
          () => countError = t(
            'The count changed. Review the current session again.',
            'Тооллого өөрчлөгдлөө. Одоогийн тооллогыг дахин шалгана уу.',
          ),
        );
        return;
      }
      if (w.connected) {
        await submitOnline(snapshot);
      } else {
        act(batch.submit);
      }
    } finally {
      if (mounted) setState(() => finishing = false);
    }
  }

  Future<void> submitOnline(List<CountEntry> snapshot) async {
    final batch = w.counts, branch = w.branch, session = w.session;
    if (w.sending) return;
    late String report;
    bool verified = false;
    setState(() => countError = null);
    try {
      final rows = batch.serverRows(w);
      final ok = await _saveToServer(
        context,
        w,
        (api, scope) async {
          if (w.session != session ||
              w.branch != branch ||
              w.counts != batch ||
              !listEquals(snapshot, batch.draft(branch))) {
            throw _refreshNeeded;
          }
          final response = await api.submitCount(scope, rows);
          report = response['data']['id'].toString();
          if (w.session != session || w.counts != batch) return;
          // The server already assigned this invoice an ID. Never offer a
          // second send just because its readback failed.
          batch.acknowledge(branch, snapshot);
          w.commit();
          // Even one stock line may carry different counts on several shelves.
          try {
            final received = await api.counts(scope, id: report);
            verified = CountBatches.matchesReport(rows, received, scope);
          } on InvoiceSignInExpired {
            rethrow;
          } catch (_) {
            verified = false;
          }
        },
        refresh: false,
        onFailure: (message) {
          if (mounted) setState(() => countError = message);
        },
      );
      if (!mounted || !ok || w.counts != batch) return;
      if (verified) {
        _warehouseSuccess(
          context,
          t(
            'Count #$report sent for approval.',
            '#$report тооллогыг батлуулахаар илгээлээ.',
          ),
        );
      }
      setState(() {
        expanded = false;
        recent = null;
        lastInvoice = (
          batch: batch,
          branch: branch,
          number: report,
          awaiting: true,
          status: verified
              ? t('Sent for approval', 'Батлуулахаар илгээсэн')
              : t('Sent · Check details', 'Илгээсэн · Мэдээллийг шалгана уу'),
        );
        countError = verified
            ? null
            : t(
                'Could not verify every line or receipt change. Check Count history before approval. Do not resubmit.',
                'Бүх мөр болон падааны засварыг баталгаажуулж чадсангүй. Батлахаас өмнө тооллогын түүхийг шалгана уу. Дахин бүү илгээгээрэй.',
              );
      });
    } on StateError catch (e) {
      if (mounted) setState(() => countError = e.message);
    }
  }

  // A server approval confirms the count only. Never overwrite an explicit
  // local "Sync needed" result while receipt or shelf changes are pending.
  void updateFromReports(List<WarehouseApiRow> reports) {
    final last = lastInvoice;
    if (last == null || !last.awaiting || last.number == null) return;
    final current = reports
        .where((r) => r['id']?.toString() == last.number)
        .singleOrNull;
    final status = switch (current?['status']) {
      'approved' => t('Approved', 'Баталсан'),
      'rejected' => t('Rejected', 'Татгалзсан'),
      _ => null,
    };
    if (status != null) setDecision(last.number!, status);
  }

  void setDecision(String id, String status) {
    final last = lastInvoice;
    if (!mounted ||
        last == null ||
        last.number != id ||
        last.batch != w.counts ||
        last.branch != w.branch) {
      return;
    }
    setState(() {
      lastInvoice = (
        batch: last.batch,
        branch: last.branch,
        number: id,
        status: status,
        awaiting: false,
      );
      countError = null;
    });
  }

  Future<void> history({bool review = false}) {
    if (w.connected) {
      if (w.remote == null) return Future.value();
      return showDialog<void>(
        context: context,
        builder: (_) => _ServerCountHistory(
          w,
          review: review,
          onStatus: setDecision,
          onReports: updateFromReports,
          onReplacement: (id, verified) {
            if (!mounted) return;
            setState(() {
              lastInvoice = (
                batch: w.counts,
                branch: w.branch,
                number: id,
                awaiting: true,
                status: verified
                    ? t('Sent for approval', 'Батлуулахаар илгээсэн')
                    : t(
                        'Sent · Check details',
                        'Илгээсэн · Мэдээллийг шалгана уу',
                      ),
              );
              countError = verified
                  ? null
                  : t(
                      'Check count #$id in history. Do not resubmit.',
                      '#$id тооллогыг түүхээс шалгана уу. Дахин бүү илгээгээрэй.',
                    );
            });
          },
        ),
      );
    }
    final records = w.counts.history(w.branch);
    return showDialog<void>(
      context: context,
      builder: (_) => _Sheet(
        title: t('Count history', 'Тооллогын түүх'),
        maxWidth: 760,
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
            _countRows(
              w,
              'count-history',
              records,
              (r) => ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: Text(
                  '${r.id}  ·  ${r.approved! ? t("Approved", "Баталсан") : t("Rejected", "Татгалзсан")}',
                  style: txt(14, FontWeight.w700, r.approved! ? teal : red),
                ),
                subtitle: Text(
                  '${stamp(r.reviewed!)}  ·  ${r.entries.length} ${t("lines", "мөр")}',
                  style: txt(12, FontWeight.w500, muted),
                ),
                children: [
                  label(
                    '${t("Submitted", "Илгээсэн")}  ${stamp(r.submitted)}',
                    size: 12,
                    color: muted,
                  ),
                  gap(8),
                  _CountTotals.entries(w, r.entries),
                  _countRows(
                    w,
                    'count-history-${r.id}',
                    r.entries,
                    (e) => countLine(e),
                  ),
                  gap(10),
                ],
              ),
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
    final canReview =
        w.connected &&
        w.remote != null &&
        w.session != null &&
        CountAccess.fromUser(w.session!.access) != CountAccess.none;
    final last = lastInvoice;
    final completed =
        last != null && last.batch == w.counts && last.branch == w.branch;
    final title = request != null
        ? '${t("Count invoice", "Тооллогын падаан")} ${request.id}'
        : completed && last.number != null
        ? '${t("Count invoice", "Тооллогын падаан")} #${last.number}'
        : t('Count session', 'Одоогийн тооллого');
    return Panel(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 4,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    decoration: BoxDecoration(
                      color: soft,
                      borderRadius: radius(10),
                    ),
                    padding: const EdgeInsets.all(9),
                    child: Icon(
                      completed && lines.isEmpty
                          ? Icons.task_alt_rounded
                          : Icons.assignment_outlined,
                      color: completed && lines.isEmpty ? teal : indigo,
                      size: 21,
                    ),
                  ),
                  gap(10),
                  Flexible(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        label(
                          title,
                          weight: FontWeight.w800,
                          size: 17,
                          lines: 2,
                        ),
                        gap(3),
                        Text(
                          request != null
                              ? '${t("Awaiting approval", "Зөвшөөрөл хүлээж байна")}  ·  ${stamp(request.submitted)}'
                              : completed
                              ? '${w.branchName}  ·  ${last.status}'
                              : lines.isEmpty
                              ? w.branchName
                              : _countSummary(w, lines),
                          style: txt(
                            12,
                            FontWeight.w600,
                            completed ? teal : muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              Wrap(
                spacing: 4,
                runSpacing: 4,
                children: [
                  TextButton.icon(
                    key: const ValueKey('count-history'),
                    onPressed: () => history(),
                    icon: const Icon(Icons.history_rounded, size: 18),
                    label: Text(t('Count history', 'Тооллогын түүх')),
                  ),
                  if (canReview)
                    OutlinedButton.icon(
                      key: const ValueKey('review-count-invoices'),
                      icon: const Icon(Icons.fact_check_outlined, size: 18),
                      onPressed: () => history(review: true),
                      label: Text(t('Review invoices', 'Падаан хянах')),
                    ),
                ],
              ),
            ],
          ),
          if (lines.isNotEmpty) ...[
            gap(12),
            _CountTotals.entries(w, lines),
          ] else ...[
            gap(8),
            Text(
              t(
                'Scan a lot number or select a product. Finish the count to send all lines for one approval.',
                'Цувралын дугаар уншуулах эсвэл бараа сонгож тооллогоо эхлүүлнэ үү. Дуусахад бүх мөрийг нэг падаанаар илгээнэ.',
              ),
              style: txt(13, FontWeight.w400, muted),
            ),
          ],
          if (unfinished.isNotEmpty)
            Text(
              t(
                'Finish or discard the open entries before sending.',
                'Дуусаагүй мөрүүдийг хадгалах эсвэл устгасны дараа илгээнэ үү.',
              ),
              style: txt(13, FontWeight.w600, red),
            ),
          if (unfinished.isNotEmpty)
            _countRows(
              w,
              'count-unfinished',
              unfinished,
              (d) => Row(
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
            ),
          if (lines.isNotEmpty)
            _countRows(
              w,
              'count-draft',
              expanded || request != null ? lines : lines.take(1).toList(),
              (e) => countLine(e, editable: request == null),
            ),

          if (countError != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(countError!, style: txt(13, FontWeight.w600, red)),
            ),
          if (lines.isNotEmpty) ...[
            Divider(height: 1, color: line),
            gap(10),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 10,
              runSpacing: 8,
              children: [
                if (request == null && lines.length > 1)
                  TextButton.icon(
                    key: const ValueKey('toggle-count-lines'),
                    icon: Icon(
                      expanded ? Icons.expand_less : Icons.expand_more,
                      size: 18,
                    ),
                    onPressed: () => setState(() => expanded = !expanded),
                    label: Text(
                      expanded
                          ? t('Show less', 'Хураах')
                          : t(
                              'Show all ${lines.length} lines',
                              'Бүх ${lines.length} мөрийг харах',
                            ),
                    ),
                  )
                else if (request == null)
                  Text(
                    t(
                      'Add more products or review this invoice.',
                      'Бараа нэмж эсвэл падаанаа шалгана уу.',
                    ),
                    style: txt(13, FontWeight.w500, muted),
                  ),
                if (request == null)
                  FilledButton.icon(
                    key: const ValueKey('finish-count'),
                    icon: const Icon(Icons.fact_check_outlined, size: 18),
                    onPressed: unfinished.isNotEmpty || finishing || w.sending
                        ? null
                        : finishCount,
                    label: Text(t('Finish count', 'Тооллого дуусгах')),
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
                    label: Text(t('Approve invoice', 'Падаан батлах')),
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

  Future<void> loadVariants(Product product) async {
    if (loadingVariants.contains(product)) return;
    setState(() => loadingVariants.add(product));
    try {
      await w.ensureVariants(product);
    } catch (_) {
      if (mounted) {
        notify(
          t(
            'Could not load variants. Try again.',
            'Хувилбаруудыг ачаалж чадсангүй. Дахин оролдоно уу.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => loadingVariants.remove(product));
    }
  }

  List<_CountProduct> catalog(Map<String, _LotTotals> totals) {
    final lots = <String, List<Item>>{};
    for (final i in w.items) {
      (lots[i.spec.id] ??= []).add(i);
    }
    final terms = _searchWords(search.text);
    bool contains(String s) =>
        terms.isEmpty || terms.every(s.toLowerCase().contains);
    final byProduct = <String, List<Variant>>{};
    for (final v in w.book.variants) {
      (byProduct[v.product.id] ??= []).add(v);
    }
    final rows = <_CountProduct>[];
    for (final product in w.book.products) {
      if (brand.isNotEmpty && !sameBrand(product.manufacturer, brand)) {
        continue;
      }
      final title = [
        product.name,
        product.mongolianName,
        product.manufacturer,
        product.code,
      ].join(' ');
      final variants = byProduct[product.id] ?? const <Variant>[];
      final matching = <_CountVariant>[];
      for (final v in variants) {
        final items = lots[v.id] ?? [];
        final common = [
          title,
          v.ref,
          v.barcode,
          v.label,
          v.size,
          v.weight,
          v.color,
          v.unit,
        ].join(' ');
        final variantMatches = contains(common);
        if (items.isEmpty) {
          if (filter != _CountFilter.variance && variantMatches) {
            matching.add((v, <Item>[]));
          }
          continue;
        }
        final list = items.where((i) {
          final staged = totals[i.id]?.staged;
          if (!variantMatches &&
              !contains(
                '$common ${i.shelf} ${staged?.shelf ?? ''} ${i.lot} ${staged?.reportLot ?? ''} ${date(i.expiry)} ${warehouse(i)}',
              )) {
            return false;
          }
          final last = totals[i.id]?.last;
          return switch (filter) {
            _CountFilter.all => true,
            _CountFilter.unchecked => staged == null,
            _CountFilter.variance =>
              staged?.changed ?? ((last?.delta ?? 0) != 0),
            _CountFilter.unplaced => w.connected && i.shelf.isEmpty,
          };
        }).toList();
        if (list.isNotEmpty) {
          final index = recent == null
              ? -1
              : list.indexWhere((i) => i.id == recent);
          if (index > 0) list.insert(0, list.removeAt(index));
          matching.add((v, list));
        }
      }
      if (matching.isEmpty &&
          (variants.isNotEmpty ||
              filter == _CountFilter.variance ||
              !contains(title))) {
        continue;
      }
      final index = recent == null
          ? -1
          : matching.indexWhere((r) => r.$2.any((i) => i.id == recent));
      if (index > 0) matching.insert(0, matching.removeAt(index));
      if (index >= 0) {
        rows.insert(0, (product, matching));
      } else {
        rows.add((product, matching));
      }
    }
    return rows;
  }

  @override
  Widget build(BuildContext context) {
    final totals = <String, _LotTotals>{};
    for (final m in w.log) {
      (totals[m.itemId] ??= _LotTotals()).observe(m);
    }
    // Index once for the filters, scanner, and visible lot rows. No draft
    // copies or full session scans per product while the counter types.
    for (final entry in pending?.entries ?? draft) {
      final id = entry.itemId;
      if (id != null) (totals[id] ??= _LotTotals()).staged = entry;
    }
    final rows = catalog(totals);
    void submitCode(String code) {
      if (!mounted || code.trim().isEmpty) return;
      setState(() {
        search.value = TextEditingValue(
          text: code,
          selection: TextSelection.collapsed(offset: code.length),
        );
        recent = null;
      });
      // A handheld reader can submit before the most recent key was painted.
      final result = catalog(totals);
      if (result.length != 1) return;
      final (product, variants) = result.single;
      final unlisted = w.remote?.needsVariantsFor(product) == true;
      if (variants.length == 1) {
        final (spec, items) = variants.single;
        final scannedLots = items.where((i) => Locations.same(i.lot, code));
        if (scannedLots.length == 1) {
          open(spec, scannedLots.single);
          return;
        }
        final exact = [
          spec.barcode,
          spec.ref,
          ...items.map((i) => i.lot),
        ].any((s) => s.toLowerCase() == code.trim().toLowerCase());
        if (exact && items.length > 1) {
          chooseLot(spec);
          return;
        }
        if ((!unlisted || exact) &&
            (items.length == 1 || (items.isEmpty && !w.connected))) {
          open(spec, items.firstOrNull);
          return;
        }
      }
      if (unlisted) loadVariants(product);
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
                  OutlinedButton.icon(
                    key: const ValueKey('refresh-count'),
                    onPressed: finishing || w.sending || w.onlineBusy
                        ? null
                        : refreshCount,
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    label: Text(t('Refresh', 'Шинэчлэх')),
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
                      onChanged: (_) => setState(() => recent = null),
                      onSubmitted: submitCode,
                      decoration: InputDecoration(
                        prefixIcon: ProductScanButton(
                          key: const ValueKey('count-scan'),
                          w: w,
                          onCode: submitCode,
                        ),
                        hintText: t(
                          'Product, lot number or shelf',
                          'Бараа, цувралын дугаар, тавиур',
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
                      backgroundColor: cardSurface,
                      labelStyle: txt(
                        13,
                        FontWeight.w600,
                        f == filter ? indigo : muted,
                      ),
                      onSelected: (_) => setState(() {
                        filter = f;
                        recent = null;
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
                      if (search.text.trim().isNotEmpty &&
                          w.remote != null &&
                          w.book.products.any(w.remote!.needsVariantsFor)) ...[
                        gap(6),
                        Text(
                          t(
                            'Some lot numbers load by product. Search by name, choose Load variants, then scan again.',
                            'Зарим цувралын дугаарыг бараагаар нь ачаална. Нэрээр нь хайж, “Хувилбар харах” дээр дараад дахин уншуулна уу.',
                          ),
                          textAlign: TextAlign.center,
                          style: txt(13, FontWeight.w400, muted),
                        ),
                      ],
                      gap(6),
                      TextButton(
                        onPressed: () => setState(() {
                          search.clear();
                          brand = '';
                          recent = null;
                          filter = _CountFilter.all;
                        }),
                        child: Text(t('Clear filters', 'Шүүлтүүр арилгах')),
                      ),
                    ],
                  ),
                )
              else
                _countRows(
                  w,
                  'count',
                  rows,
                  (row) => Padding(
                    padding: const EdgeInsets.only(bottom: 11),
                    child: productPanel(row.$1, row.$2, totals, compact),
                  ),
                  resetKey: resultKey,
                ),
            ],
          ],
        );
      },
    );
  }

  Object get resultKey => (w.branch, search.text, brand, filter, recent);

  Widget productPanel(
    Product product,
    List<_CountVariant> variants,
    Map<String, _LotTotals> totals,
    bool compact,
  ) {
    final unlisted = w.remote?.needsVariantsFor(product) == true;
    final loading = loadingVariants.contains(product);
    final first = variants.firstOrNull;
    final image = first?.$2.firstOrNull;
    final photo = first?.$1.photos.firstOrNull;
    return Panel(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Ink(
            color: paper,
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
            child: Row(
              children: [
                if (!compact) ...[
                  image != null
                      ? itemIcon(image)
                      : photo != null
                      ? _Photo(photo, size: 38)
                      : tileIcon(Icons.inventory_2_outlined, indigo),
                  gap(12),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      label(
                        product.name,
                        weight: FontWeight.w700,
                        size: 15,
                        lines: 2,
                      ),
                      if (product.manufacturer.isNotEmpty)
                        label(
                          product.manufacturer,
                          size: 12,
                          color: muted,
                          lines: 2,
                        ),
                    ],
                  ),
                ),
                if (unlisted) ...[
                  gap(6),
                  TextButton(
                    key: ValueKey('count-variants-${product.id}'),
                    onPressed: loading ? null : () => loadVariants(product),
                    child: Text(
                      loading
                          ? t('Loading…', 'Ачаалж байна…')
                          : t('Load variants', 'Хувилбар харах'),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (variants.isEmpty && !unlisted)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
              child: label(
                t('No registered variants', 'Хувилбар бүртгэлгүй'),
                size: 13,
                color: muted,
              ),
            ),
          if (variants.isNotEmpty)
            _countRows(
              w,
              'count-variants-page-${product.id}',
              variants,
              (row) => variantPanel(row.$1, row.$2, totals, compact),
              resetKey: resultKey,
            ),
        ],
      ),
      pad: 0,
    );
  }

  Widget variantPanel(
    Variant v,
    List<Item> items,
    Map<String, _LotTotals> totals,
    bool compact,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Divider(height: 1, color: line),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Row(
          children: [
            Expanded(
              child: label(
                {
                  v.ref,
                  v.label,
                  if (items.every((i) => i.lot.isEmpty)) v.barcode,
                }.where((s) => s.isNotEmpty).join('  ·  '),
                color: indigo,
                size: 13,
                lines: 3,
              ),
            ),
          ],
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
        child: Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            if (items.isNotEmpty)
              OutlinedButton.icon(
                key: ValueKey('count-choose-${v.id}'),
                onPressed: () => chooseLot(v),
                icon: const Icon(Icons.inventory_2_outlined, size: 17),
                label: Text(t('Choose lot', 'Цуврал сонгох')),
              ),
            if (w.connected)
              _CountReceiptAction(w: w, spec: v)
            else
              TextButton.icon(
                key: ValueKey('count-new-${v.id}'),
                onPressed: () => open(v),
                icon: const Icon(Icons.add, size: 18),
                label: Text(
                  compact
                      ? t('Lot', 'Цуврал')
                      : t('New lot / shelf', 'Цуврал / тавиур нэмэх'),
                ),
              ),
          ],
        ),
      ),
      if (items.isEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              label(
                _countPrice(w, v),
                size: 13,
                lines: 2,
                weight: FontWeight.w600,
              ),
              gap(4),
              label(
                !w.connected
                    ? t(
                        'No shelf at ${w.branchName} yet.',
                        '${w.branchName} салбарт тавиур сонгоогүй.',
                      )
                    : w.remote?.stockAvailable == true
                    ? t(
                        'No available lot at ${w.branchName}.',
                        '${w.branchName} салбарт үлдэгдэлтэй цуврал алга.',
                      )
                    : t(
                        'Stock balances unavailable',
                        'Үлдэгдлийн мэдээлэл алга',
                      ),
                size: 13,
                color: muted,
                lines: 2,
              ),
            ],
          ),
        )
      else
        _countRows(
          w,
          'count-lots-${v.id}',
          items,
          (i) => Column(
            children: [
              Divider(height: 1, color: line),
              lotRow(i, totals[i.id] ?? _LotTotals(), compact),
            ],
          ),
          resetKey: resultKey,
        ),
    ],
  );

  Widget lotRow(Item i, _LotTotals totals, bool compact) {
    final last = totals.last;
    final staged = totals.staged;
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
        gap(4),
        label(
          _countPrice(w, i.spec, i),
          size: 13,
          weight: FontWeight.w600,
          lines: 2,
        ),
        if (w.connected) _CountReceiptAction(w: w, spec: i.spec, item: i),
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
          tooltip: w.barcodeLotLabel,
          onPressed: () => showBarcodeLabel(context, w, i.spec, item: i),
          icon: Icon(Icons.qr_code_rounded, size: 20, color: muted),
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
      color: i.id == recent ? soft : cardSurface,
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
