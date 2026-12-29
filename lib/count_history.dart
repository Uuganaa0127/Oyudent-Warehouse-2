part of 'main.dart';

class _ServerCountHistory extends StatefulWidget {
  const _ServerCountHistory(
    this.w, {
    this.review = false,
    this.initialId,
    this.onStatus,
    this.onReports,
    this.onReplacement,
  });
  final Workspace w;
  final bool review;
  final String? initialId;
  final void Function(String id, String status)? onStatus;
  final ValueChanged<List<WarehouseApiRow>>? onReports;
  final void Function(String id, bool verified)? onReplacement;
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
  ({num expected, num counted})? totals;
  final changes = <WarehouseApiRow, _CountChange>{};
  final moves = <WarehouseApiRow, List<_CountShelfMove>>{};
  final pendingIds = <String>{};
  _CountCorrection? correction;
  final issues = <String, _CountIssue>{};
  bool get editing => correction?.dirty == true;
  bool invalidChanges = false;
  String? receiptMessage;
  int generation = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_open());
  }

  Future<void> _open() async {
    await load(queue: widget.review && access != CountAccess.none);
    final id = widget.initialId;
    if (!mounted || !active || id == null || error != null) return;
    final match = rows.where((row) => row['id']?.toString() == id).singleOrNull;
    if (match != null) await load(detail: match);
  }

  // Re-read the header as well as the lines. A decision made on a second
  // PC must replace the approval button with the current report status.
  Future<void> refreshReport(WarehouseApiRow selected) async {
    if (!active || busy || w.sending) return;
    final id = selected['id']?.toString();
    await w.refreshOnline();
    if (!mounted || !active || busy) return;
    final version = generation + 1;
    await load();
    if (!mounted || !active || generation != version || error != null) return;
    final current = rows.where((r) => r['id']?.toString() == id).singleOrNull;
    if (current != null) await load(detail: current);
  }

  // Each stock row already includes all of its shelf placements. Aggregate
  // the full report once, independently of which page is currently visible.
  ({num expected, num counted})? reportTotals(List<WarehouseApiRow> lines) {
    num expected = 0, counted = 0;
    for (final row in lines) {
      final before = num.tryParse('${row['expected']}');
      final after = num.tryParse('${row['counted']}');
      if (before == null ||
          !before.isFinite ||
          after == null ||
          !after.isFinite) {
        return null;
      }
      expected += before;
      counted += after;
    }
    if (lines.isEmpty || !expected.isFinite || !counted.isFinite) return null;
    return (expected: expected, counted: counted);
  }

  Future<void> load({bool? queue, WarehouseApiRow? detail}) async {
    if (!active) return;
    final version = ++generation;
    setState(() {
      busy = true;
      error = null;
      rows = [];
      totals = null;
      changes.clear();
      moves.clear();
      correction = null;
      issues.clear();
      invalidChanges = false;
      receiptMessage = null;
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
      final complete =
          detail != null &&
          ((detail['n'] == null && !review) ||
              int.tryParse('${detail['n']}') == result.length);
      final sums = complete ? reportTotals(result) : null;
      // Another reviewer can decide between the list and detail requests.
      // Only a complete, consistently stamped detail can supersede pending.
      var current = detail;
      if (sums != null && detail?['status'] == 'pending') {
        final decision = result.first['status'];
        if ((decision == 'approved' || decision == 'rejected') &&
            result.every(
              (row) =>
                  row['report_id']?.toString() == id &&
                  row['branch_id']?.toString() == source.scope &&
                  row['status'] == decision,
            )) {
          current = {
            ...detail!,
            'status': decision,
            for (final key in ['reviewer', 'reason', 'reviewed_at'])
              if (result.first.containsKey(key)) key: result.first[key],
          };
        }
      }
      if (detail != null &&
          review &&
          (sums == null ||
              result.any(
                (row) =>
                    row['status'] != null &&
                    row['status'] != current?['status'],
              ))) {
        throw WarehouseApiException(
          'Incomplete count report. Refresh before reviewing.',
          'Тооллогын тайлан дутуу байна. Шинэчилж шалгана уу.',
        );
      }
      setState(() {
        busy = false;
        report = current;
        rows = result;
        totals = sums;
        if (detail == null) {
          pendingIds.clear();
          if (review) {
            pendingIds.addAll(
              result
                  .where((r) => r['status'] == 'pending' && r['id'] != null)
                  .map((r) => r['id'].toString()),
            );
          }
        }
        if (current != null) {
          if (review &&
              access == CountAccess.decide &&
              sums != null &&
              id != null) {
            correction = _CountCorrection(w, source.scope, id, result)
              ..restore(current);
            rows = correction!.preview;
          }
          readProposals();
        }
      });
      widget.onReports?.call(current == null ? result : [current]);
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

  void readProposals() {
    changes.clear();
    moves.clear();
    invalidChanges = false;
    totals = reportTotals(rows);
    final stocks = <String>{};
    for (final row in rows) {
      final stock = _CountCorrection.stock(row);
      var field = 'lot';
      try {
        final change = _CountChange.read(row, source.scope);
        if (change != null) changes[row] = change;
        field = 'shelf';
        final shelves = _CountShelfMove.read(row, source.scope);
        if (shelves.isNotEmpty) moves[row] = shelves;
        field = 'quantity';
        if (row['stock_id'] != null && !stocks.add(stock)) {
          throw const FormatException();
        }
        // Surface known stale placements as soon as the invoice opens.
        // A retry of an approved move instead checks whether it already ran.
        final current = w.remote;
        if (current != null && report?['status'] == 'pending' && review) {
          for (final move in shelves) {
            move.validate(w, current);
          }
        }
      } on _CountIssue catch (issue) {
        issues[stock] = issue;
      } on FormatException {
        invalidChanges = true;
        issues[stock] = _CountIssue(
          stock,
          field,
          switch (field) {
            'lot' => 'The saved lot, expiry or price does not match this stock. Re-enter the correction.',
            'shelf' => 'The saved shelf move does not match the counted quantity. Choose the shelf again.',
            _ =>
              'Duplicate stock line. Review both lines before counting again.',
          },
          switch (field) {
            'lot' => 'Цуврал, хугацаа эсвэл үнэ энэ үлдэгдэлтэй тохирохгүй байна. Засварыг дахин оруулна уу.',
            'shelf' => 'Тавиурын шилжилт тоолсон тоотой таарахгүй байна. Тавиурыг дахин сонгоно уу.',
            _ => 'Үлдэгдлийн мөр давхардсан байна. Давхар мөрийг шалгана уу.',
          },
        );
      }
    }
  }

  void showFailure(Object problem, {String? stock}) {
    if (!mounted || !active) return;
    final reason = problem is _CountIssue ? problem : null;
    final id = reason?.stock ?? stock ?? '';
    final message = problem is StateError
        ? problem.message
        : _submissionError(w, problem);
    setState(() {
      if (id.isNotEmpty && rows.any((r) => _CountCorrection.stock(r) == id)) {
        issues[id] = reason ?? _CountIssue(id, 'receipt', message, message);
        receiptMessage = null;
      } else {
        receiptMessage = message;
      }
    });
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
  String invoiceName(WarehouseApiRow row) =>
      '${t("Count invoice", "Тооллогын падаан")} #${row['id'] ?? "—"}';

  Widget totalBand() => _CountTotals(
    w: w,
    lines: rows.length,
    expected: totals!.expected,
    counted: totals!.counted,
  );

  bool get canReview =>
      active &&
      review &&
      access == CountAccess.decide &&
      !busy &&
      error == null &&
      totals != null;
  bool get pending => canReview && report?['status'] == 'pending';
  bool get canDecide => pending && !editing;
  bool get canEdit =>
      correction != null &&
      !correction!.started &&
      (pending || (canReview && report?['status'] == 'rejected' && editing));
  bool get canSync =>
      canReview &&
      report?['status'] == 'approved' &&
      (changes.isNotEmpty || moves.isNotEmpty) &&
      !invalidChanges;

  // Re-check the whole invoice, including lines outside the visible page.
  // A receipt retry may also occur on a different computer.
  Future<void> verifyReport(WarehouseApi api, String id, String status) async {
    final original = correction?.original ?? rows;
    final latest = await api.reviewCounts(source.scope, id: id);
    final changed = WarehouseApiException(
      'Count #$id changed on the server. Reopen it and review the latest lines.',
      '#$id тооллого сервер дээр өөрчлөгдсөн. Дахин нээж шинэ мөрүүдийг шалгана уу.',
    );
    if (latest.length != original.length ||
        latest.any((row) => row['status'] != null && row['status'] != status)) {
      throw changed;
    }
    // Go stamps every detail line with the live report status and branch.
    // Older servers need one more read of the full queue for those checks.
    if (latest.any(
      (r) =>
          r['report_id']?.toString() != id ||
          r['branch_id']?.toString() != source.scope ||
          r['status'] == null,
    )) {
      final reports = await api.reviewCounts(source.scope);
      final current = reports
          .where((r) => r['id'].toString() == id)
          .singleOrNull;
      if (current == null ||
          current['status'] != status ||
          current['n'].toString() != original.length.toString()) {
        throw changed;
      }
    }
    // Compare all lines in linear time, preserving duplicate counts and
    // accepting reordered reports and placements.
    String snapshot(WarehouseApiRow row) => jsonEncode([
      row['stock_id'],
      row['product'],
      row['detail'],
      row['variant_id'],
      row['warehouse_id'],
      row['batch'] ?? row['batch_number'],
      row['shelf'] ?? row['location_code'],
      row['location_id'],
      row['balance'],
      row['expected'],
      row['counted'],
      row['expiration_date'],
      row['note'],
      if (row['placements'] is List)
        ([
          for (final p in (row['placements'] as List).whereType<Map>())
            jsonEncode([
              p['location_id'],
              p['code'],
              p['expected'],
              p['counted'],
              p['note'],
            ]),
        ]..sort()),
    ]);
    final remaining = <String, int>{};
    for (final row in original) {
      remaining.update(snapshot(row), (n) => n + 1, ifAbsent: () => 1);
    }
    for (final row in latest) {
      final key = snapshot(row);
      final n = remaining[key];
      if (n == null || n == 0) throw changed;
      remaining[key] = n - 1;
    }
  }

  // The queue only has report headers. Compare exact stock IDs in the
  // nearest pending reports, never names, barcodes or lot labels.
  Future<String?> _overlapNotice(WarehouseApi api, String id) async {
    final stocks = {
      for (final row in rows)
        if (row['stock_id'] != null) row['stock_id'].toString(),
    };
    final others = pendingIds.where((other) => other != id).toList();
    if (others.isEmpty || stocks.isEmpty) return null;
    final conflicts = <String>[];
    var incomplete = others.length > 8;
    Future<void> check(String other) async {
      try {
        final lines = await api.reviewCounts(source.scope, id: other);
        if (lines.any(
          (line) =>
              (line['status'] == null || line['status'] == 'pending') &&
              stocks.contains(line['stock_id']?.toString()),
        )) {
          conflicts.add('#$other');
        }
      } on InvoiceSignInExpired {
        rethrow;
      } on Exception {
        incomplete = true;
      }
    }

    for (var start = 0; start < math.min(8, others.length); start += 4) {
      if (!active || !mounted) throw _refreshNeeded;
      await Future.wait(others.skip(start).take(4).map(check));
    }
    if (conflicts.isNotEmpty) {
      final numbers = (conflicts..sort()).join(', ');
      return t(
        'The same stock also appears in pending count $numbers. Compare the proposals and approve only the correct count. This decision covers every line of #$id.',
        'Энэ үлдэгдэл $numbers тооллогод давхар орсон байна. Өөрчлөлтийг харьцуулж зөвхөн зөв тооллогыг батална уу. Шийдвэр #$id падааны бүх мөрд үйлчилнэ.',
      );
    }
    return incomplete
        ? t(
            'Some pending counts could not be compared. Check for duplicate lines before approving.',
            'Хүлээгдэж буй зарим тооллогыг харьцуулж чадсангүй. Батлахын өмнө давхардсан мөр байгаа эсэхийг шалгана уу.',
          )
        : null;
  }

  Future<void> editLine(WarehouseApiRow row) async {
    final draft = correction, current = w.remote;
    if (!canEdit ||
        current == null ||
        draft == null ||
        w.sending ||
        w.onlineBusy) {
      return;
    }
    final stock = _CountCorrection.stock(row);
    try {
      final edit = await draft.edit(
        context,
        current,
        row,
        changes[row],
        moves[row] ?? const [],
        issues[stock],
      );
      if (!mounted || !canEdit || edit == null || draft != correction) return;
      setState(() {
        draft.edits[stock] = edit;
        draft.save();
        rows = draft.preview;
        issues.remove(stock);
        receiptMessage = null;
        readProposals();
      });
    } catch (e) {
      showFailure(e, stock: stock);
    }
  }

  void toggleExcluded(String stock) {
    final draft = correction;
    if (!canEdit ||
        draft == null ||
        draft.original
                .where((r) => _CountCorrection.stock(r) == stock)
                .length !=
            1 ||
        (!draft.excluded.contains(stock) && rows.length < 2)) {
      return;
    }
    setState(() {
      if (!draft.excluded.remove(stock)) draft.excluded.add(stock);
      draft.save();
      rows = draft.preview;
      issues.remove(stock);
      receiptMessage = null;
      readProposals();
    });
  }

  String omittedLabel(WarehouseApiRow row) => summary([
    t('Excluded', 'Хассан'),
    row['product'] ?? row['product_name'] ?? row['stock_id'],
    row['detail'],
    '${quantity(row['expected'])} → ${quantity(row['counted'])}',
  ]);

  void discardChanges() {
    final draft = correction!;
    setState(() {
      draft.edits.clear();
      draft.excluded.clear();
      draft.save();
      rows = draft.original;
      issues.clear();
      receiptMessage = null;
      readProposals();
    });
  }

  Future<void> replaceCount() async {
    final draft = correction;
    if (!canReview ||
        draft == null ||
        !editing ||
        invalidChanges ||
        w.sending) {
      return;
    }
    final id = draft.id;
    final replacing = pending;
    final current = w.remote;
    if (current == null ||
        current.scope != draft.branch ||
        (!replacing && report?['reason'] != draft.rejection)) {
      return;
    }
    bool valid() =>
        mounted &&
        active &&
        canReview &&
        correction == draft &&
        w.remote == current &&
        current.scope == draft.branch;
    setState(() {
      issues.clear();
      receiptMessage = null;
    });
    try {
      final body = draft.payload();
      if (!draft.started) {
        await _savingOnline(
          context,
          w,
          (source) async {
            draft.validate(source, body);
            await _CountReceiptPlan.prepare(
              w,
              source,
              changes.values.toList(),
              reportRows: body,
              moves: moves.values.expand((m) => m).toList(),
            );
          },
          progressMessage: t(
            'Checking corrected lines…',
            'Зассан мөрүүдийг шалгаж байна…',
          ),
        );
      }
      if (!mounted || !valid()) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => _Sheet(
          title: t('Correct count #$id', '#$id тооллогыг засах'),
          footer: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(t('Cancel', 'Цуцлах')),
              ),
              FilledButton(
                key: const ValueKey('confirm-count-replacement'),
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(
                  replacing
                      ? t('Reject and resubmit', 'Буцааж дахин илгээх')
                      : t('Retry submission', 'Дахин илгээх'),
                ),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(branchName, style: txt(14, FontWeight.w700, indigo)),
              gap(8),
              totalBand(),
              gap(12),
              Text(
                replacing
                    ? t(
                        'Reject the original #$id and send all corrected lines together as a new count for approval? The original stays in history. If sending fails, reopen #$id to retry.',
                        'Анхны #$id тайланг буцааж, зассан бүх мөрийг нэг шинэ тооллогоор батлуулахаар илгээх үү? Эх тайлан түүхэнд үлдэнэ. Илгээж чадахгүй бол #$id-аас дахин оролдоно уу.',
                      )
                    : t(
                        'The original #$id was rejected. Retry the same correction?',
                        'Анхны #$id тайлан буцаагдсан. Засварыг дахин илгээх үү?',
                      ),
                style: txt(14, FontWeight.w600),
              ),
              gap(10),
              Text(
                t(
                  'Stock changes only after a separate approval.',
                  'Шинэ тооллогыг баталсны дараа л үлдэгдэл өөрчлөгдөнө.',
                ),
                style: txt(13, FontWeight.w600, indigo),
              ),
              for (final row in rows.where(
                (r) => draft.edits.containsKey(_CountCorrection.stock(r)),
              )) ...[
                gap(10),
                Text(
                  summary([
                    row['product'] ?? row['product_name'] ?? row['stock_id'],
                    '${quantity(row['expected'])} → ${quantity(row['counted'])}',
                    changes[row]?.describe(w),
                    for (final m in moves[row] ?? const <_CountShelfMove>[])
                      m.describe(w),
                  ]),
                  style: txt(13, FontWeight.w600),
                ),
              ],
              for (final row in draft.omitted) ...[
                gap(8),
                Text(omittedLabel(row), style: txt(13, FontWeight.w600, red)),
              ],
            ],
          ),
        ),
      );
      if (!mounted || confirmed != true || !valid()) return;
      late String next;
      var verified = false;
      await _savingOnline(context, w, (source) async {
        final api = source.api;
        await verifyReport(api, id, replacing ? 'pending' : 'rejected');
        if (!valid()) throw _refreshNeeded;
        if (replacing) {
          draft.rejection =
              '${t('Correction of count #$id', '#$id тооллогын засвар')} · ${DateTime.now().toUtc().toIso8601String()}';
          draft.save();
          await w.flushDrafts();
          if (!valid()) throw _refreshNeeded;
          await api.decideCount(
            source.scope,
            id,
            approve: false,
            reason: draft.rejection!,
          );
          if (!valid()) throw _refreshNeeded;
          widget.onStatus?.call(id, status('rejected'));
          setState(() {
            report = {
              ...report!,
              'status': 'rejected',
              'reason': draft.rejection,
            };
            pendingIds.remove(id);
          });
        }
        draft.started = true;
        draft.save();
        await w.flushDrafts();
        if (!valid()) throw _refreshNeeded;
        final result = await api.submitCount(source.scope, body);
        next = result['data']['id'].toString();
        if (!valid() || next == id) throw _refreshNeeded;
        w.saveDraft(draft.key, null);
        try {
          final saved = await api.counts(source.scope, id: next);
          verified = CountBatches.matchesReport(body, saved, source.scope);
        } on InvoiceSignInExpired {
          rethrow;
        } catch (_) {
          verified = false;
        }
      }, progressMessage: t('Sending correction…', 'Засвар илгээж байна…'));
      if (!mounted || !active) return;
      widget.onReplacement?.call(next, verified);
      _warehouseSuccess(
        context,
        verified
            ? t(
                'Corrected count #$next sent for approval.',
                'Зассан #$next тооллогыг батлуулахаар илгээлээ.',
              )
            : t(
                'Count #$next submitted. Check history before approval. Do not resubmit.',
                '#$next тооллогыг илгээсэн. Түүхийг шалгана уу. Дахин бүү илгээгээрэй.',
              ),
      );
      Navigator.pop(context);
    } on InvoiceSignInExpired {
      if (mounted && active) {
        Navigator.pop(context);
        w.signOut();
      }
    } catch (e) {
      if (!mounted || !active) return;
      if (draft.started &&
          e is WarehouseApiException &&
          !e.uncertain &&
          [400, 403, 409, 422].contains(e.statusCode)) {
        draft.started = false;
        draft.save();
      }
      if (e is _CountIssue) {
        showFailure(e);
      } else if (report?['status'] == 'rejected') {
        setState(
          () => receiptMessage = t(
            'Original #$id rejected. Submission of the correction is unconfirmed. Your edits are saved. ${_submissionError(w, e)}',
            'Анхны #$id буцаагдсан. Засвар илгээгдсэн эсэх нь баталгаагүй. Засвар хадгалагдсан. ${_submissionError(w, e)}',
          ),
        );
      } else {
        showFailure(e);
      }
    }
  }

  Future<void> decide(bool approve, {bool retry = false}) async {
    if (retry ? !canSync : !canDecide) return;
    if (approve && invalidChanges) return;
    final id = report!['id'].toString();
    _CountReceiptPlan? plan;
    String? overlap;
    if (approve &&
        (changes.isNotEmpty || moves.isNotEmpty || pendingIds.length > 1)) {
      setState(() {
        receiptMessage = null;
        issues.clear();
      });
      try {
        plan = await _savingOnline<_CountReceiptPlan>(
          context,
          w,
          (current) async {
            if (!active || current.scope != source.scope) throw _refreshNeeded;
            final prepared = await _CountReceiptPlan.prepare(
              w,
              current,
              changes.values.toList(),
              reportRows: rows,
              moves: moves.values.expand((v) => v).toList(),
              retry: retry,
            );
            if (!retry) overlap = await _overlapNotice(current.api, id);
            return prepared;
          },
          progressMessage: t(
            'Checking receipts and shelves…',
            'Эх падаан болон тавиурыг шалгаж байна…',
          ),
        );
      } on InvoiceSignInExpired {
        if (mounted && active) {
          Navigator.pop(context);
          w.signOut();
        }
        return;
      } catch (e) {
        if (mounted && active) {
          showFailure(e);
        }
        return;
      }
      if (!mounted || !active || report?['id'].toString() != id) return;
      if (retry && plan.needsUpdate) w.recordCountCheck(id, needed: true);
      if (retry && !plan.needsUpdate) {
        w.recordCountCheck(id, needed: false);
        widget.onStatus?.call(id, status('approved'));
        setState(
          () => receiptMessage = t(
            'All changes are already saved.',
            'Бүх өөрчлөлт хадгалагдсан байна.',
          ),
        );
        await w.refreshOnline();
        return;
      }
    }
    var reason = '';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => _Sheet(
          title: invoiceName(report!),
          footer: Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            runSpacing: 6,
            children: [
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
                  retry
                      ? t('Sync changes', 'Өөрчлөлт илгээх')
                      : approve
                      ? t('Approve and update', 'Баталж шинэчлэх')
                      : t('Reject count', 'Татгалзах'),
                ),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(branchName, style: txt(13, FontWeight.w700, indigo)),
              if (overlap != null) ...[
                gap(10),
                Text(
                  overlap!,
                  key: const ValueKey('count-overlap-warning'),
                  style: txt(14, FontWeight.w700, red),
                ),
              ],
              gap(10),
              totalBand(),
              gap(12),
              Text(
                retry
                    ? t(
                        'Apply the remaining changes from this approved count?',
                        'Баталсан тооллогын үлдсэн засварыг хадгалах уу?',
                      )
                    : approve
                    ? t(
                        'Approve this entire count invoice and update stock for every line?',
                        'Тооллогын падааныг бүхэлд нь баталж, бүх мөрийн үлдэгдлийг шинэчлэх үү?',
                      )
                    : t(
                        'Reject this entire count invoice? Stock will stay unchanged.',
                        'Тооллогын падааныг бүхэлд нь буцаах уу? Үлдэгдэл өөрчлөгдөхгүй.',
                      ),
              ),
              if (plan != null && plan.needsUpdate) ...[
                gap(12),
                Text(
                  t(
                    'Warehouse saves the following changes after approval.',
                    'Баталсны дараа эдгээр өөрчлөлтийг хадгална.',
                  ),
                  style: txt(13, FontWeight.w600, indigo),
                ),
                for (final line in plan.reviewLines) ...[
                  gap(8),
                  Text(line, style: txt(13)),
                ],
              ],
              if (!retry) ...[
                gap(12),
                TextField(
                  key: const ValueKey('count-review-reason'),
                  maxLines: 2,
                  decoration: InputDecoration(
                    floatingLabelBehavior: FloatingLabelBehavior.always,
                    labelText: approve
                        ? t('Note (optional)', 'Тайлбар (заавал биш)')
                        : t('Reason for rejection', 'Татгалзах шалтгаан'),
                  ),
                  onChanged: (value) => update(() => reason = value.trim()),
                ),
              ],
            ],
          ),
        ),
      ),
    );
    if (!mounted ||
        ok != true ||
        (retry ? !canSync : !canDecide) ||
        report?['id'].toString() != id) {
      return;
    }
    bool approved = retry;
    bool decisionAttempted = false;
    _CountIssue? syncIssue;
    String? failure;
    final saved = await _saveToServer(
      context,
      w,
      (api, scope) async {
        if ((retry ? !canSync : !canDecide) || scope != source.scope) {
          throw _refreshNeeded;
        }
        if (approve || retry) {
          await verifyReport(api, id, retry ? 'approved' : 'pending');
          if (!mounted ||
              (retry ? !canSync : !canDecide) ||
              report?['id'].toString() != id) {
            throw _refreshNeeded;
          }
        }
        if (!retry) {
          decisionAttempted = true;
          await api.decideCount(scope, id, approve: approve, reason: reason);
          approved = approve;
        }
        if (approved && plan != null) {
          // The approval and the edits are separate API writes. Retain the
          // report ID if the app closes before the follow-up writes finish.
          if (active && plan.needsUpdate) w.recordCountCheck(id, needed: true);
          try {
            await plan.apply();
            if (active) w.recordCountCheck(id, needed: false);
          } on _CountIssue catch (problem) {
            syncIssue = problem;
            rethrow;
          }
        }
      },
      refresh: approve,
      onFailure: (message) => failure = message,
    );
    if (!mounted) return;
    if (saved) {
      widget.onStatus?.call(id, status(approve ? 'approved' : 'rejected'));
      _warehouseSuccess(
        context,
        retry
            ? t('Count #$id synced.', '#$id тооллогын засварыг хадгаллаа.')
            : approve
            ? t(
                'Count #$id approved and saved.',
                '#$id тооллогыг баталж хадгаллаа.',
              )
            : t('Count #$id rejected.', '#$id тооллогыг буцаалаа.'),
      );
      Navigator.pop(context);
    } else if (active && approved && plan != null) {
      widget.onStatus?.call(
        id,
        t('Approved · Sync needed', 'Баталсан · Шинэчлэх шаардлагатай'),
      );
      setState(() {
        report = {...report!, 'status': 'approved'};
        if (syncIssue != null) issues[syncIssue!.stock] = syncIssue!;
        receiptMessage = t(
          'Count #$id is approved. Check and sync the changes below. ${failure ?? ""}',
          '#$id тооллого батлагдсан. Доорх өөрчлөлтийг шалгаж шинэчилнэ үү. ${failure ?? ""}',
        );
      });
      await w.refreshOnline();
    } else if (active && !decisionAttempted) {
      // A changed report must be opened again before any decision is enabled.
      await load();
      if (mounted && active) setState(() => receiptMessage = failure);
    } else if (active) {
      // An ambiguous write must be checked against the server before retrying.
      final selected = report;
      if (selected == null) return;
      await refreshReport(selected);
      if (mounted &&
          active &&
          report?['status'] == 'pending' &&
          failure != null) {
        setState(() => receiptMessage = failure);
      }
    }
  }

  Widget statusLabel(WarehouseApiRow row) {
    final color = switch (row['status']) {
      'approved' => teal,
      'rejected' => red,
      'pending' => amber,
      _ => muted,
    };
    return badge(status(row['status']), color);
  }

  Widget reportTile(WarehouseApiRow row) {
    final info = summary([
      row['author'],
      row['saved'],
      if (row['n'] != null) '${row['n']} ${t('lines', 'мөр')}',
    ]);
    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: Panel(
        Row(
          children: [
            tileIcon(Icons.receipt_long_outlined, indigo),
            gap(12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 10,
                    runSpacing: 5,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(invoiceName(row), style: txt(15, FontWeight.w700)),
                      if (row['status'] != null) statusLabel(row),
                    ],
                  ),
                  if (info.isNotEmpty) ...[
                    gap(5),
                    Text(info, style: txt(13, FontWeight.w500, muted)),
                  ],
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, color: muted),
          ],
        ),
        key: ValueKey('count-report-${row['id']}'),
        pad: 13,
        corners: radius(12),
        onTap: row['id'] == null ? null : () => load(detail: row),
      ),
    );
  }

  Widget reportHeader(WarehouseApiRow selected) {
    final author = summary([selected['author'], selected['saved']]);
    final decision = summary([selected['reviewer'], selected['reason']]);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            TextButton.icon(
              icon: const Icon(Icons.arrow_back_rounded, size: 18),
              onPressed: () => load(),
              label: Text(t('All reports', 'Бүх тайлан')),
            ),
            if (selected['status'] != null) statusLabel(selected),
            if (!review &&
                access == CountAccess.decide &&
                selected['status'] == 'pending' &&
                !busy)
              TextButton.icon(
                onPressed: () => load(queue: true, detail: selected),
                icon: const Icon(Icons.edit_outlined, size: 16),
                label: Text(t('Review and edit', 'Хянаж засах')),
              ),
            IconButton(
              key: const ValueKey('refresh-count-report'),
              tooltip: t('Refresh', 'Шинэчлэх'),
              onPressed: busy || w.sending
                  ? null
                  : () => refreshReport(selected),
              icon: const Icon(Icons.refresh_rounded),
            ),
            if (author.isNotEmpty)
              Text(author, style: txt(13, FontWeight.w600, muted)),
          ],
        ),
        if (decision.isNotEmpty) ...[gap(6), Text(decision, style: txt(13))],
        if (totals != null) ...[
          gap(10),
          totalBand(),
        ] else if (rows.isNotEmpty)
          Text(
            t(
              'Incomplete count report. Totals unavailable.',
              'Тооллогын тайлан дутуу тул нийлбэрийг харуулах боломжгүй.',
            ),
            style: txt(13, FontWeight.w600, amber),
          ),
      ],
    );
  }

  String quantity(Object? value) {
    final n = num.tryParse('$value');
    return n != null && n.isFinite ? _invoiceMagnitude(n) : '—';
  }

  Widget placement(Map place) {
    final code = place['code']?.toString().trim() ?? '';
    final shelf = code.isNotEmpty
        ? code
        : place['location_id'] != null
        ? '${t("Location", "Байршил")} #${place['location_id']}'
        : t('Unassigned', 'Оноогоогүй');
    final note = _CountChange.displayNote(place['note']).trim();
    return Padding(
      padding: const EdgeInsets.only(top: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.shelves, size: 16, color: muted),
          gap(7),
          Expanded(
            child: Text(
              summary([
                shelf,
                '${quantity(place['expected'])} → ${quantity(place['counted'])}',
                note,
              ]),
              style: txt(13, FontWeight.w500, muted),
            ),
          ),
        ],
      ),
    );
  }

  Widget lineTile((int, WarehouseApiRow) entry) {
    final (index, row) = entry;
    final product =
        row['product'] ?? row['product_name'] ?? row['stock_id'] ?? '—';
    final batch = row['batch'] ?? row['batch_number'];
    final attributes = summary([
      row['detail'],
      if (batch?.toString().isNotEmpty == true) 'LOT $batch',
      if (row['expiration_date']?.toString().isNotEmpty == true)
        '${t("Expiry", "Дуусах хугацаа")} ${row['expiration_date']}',
      row['shelf'] ?? row['location_code'],
      row['at'],
    ]);
    final before = num.tryParse('${row['expected']}');
    final after = num.tryParse('${row['counted']}');
    final delta = before != null && after != null
        ? after - before
        : num.tryParse('${row['delta']}');
    final change = changes[row];
    final stock = _CountCorrection.stock(row);
    final issue = issues[stock];
    final edited = correction?.edits.containsKey(stock) == true;
    return Container(
      decoration: BoxDecoration(
        color: issue != null
            ? const Color(0xfffff1f2)
            : edited
            ? soft
            : cardSurface,
        border: issue != null
            ? Border.all(color: red)
            : Border(top: BorderSide(color: line)),
      ),
      padding: const EdgeInsets.all(13),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${index + 1}.', style: txt(14, FontWeight.w700, indigo)),
              gap(8),
              Expanded(
                child: Text(
                  '$product',
                  style: txt(14, FontWeight.w700, issue == null ? ink : red),
                ),
              ),
              if (delta != null && delta.isFinite) ...[
                gap(6),
                badge(
                  'Δ ${delta > 0 ? '+' : ''}${quantity(delta)}',
                  delta == 0
                      ? muted
                      : delta > 0
                      ? teal
                      : red,
                ),
              ],
            ],
          ),
          if (attributes.isNotEmpty) ...[
            gap(4),
            Text(attributes, style: txt(12, FontWeight.w500, muted)),
          ],
          if (issue != null) ...[
            gap(8),
            Text(
              issue.message(w.mn),
              key: ValueKey('count-error-$stock'),
              style: txt(13, FontWeight.w700, red),
            ),
          ],
          gap(6),
          Text(
            '${t('On hand', 'Үлдэгдэл')} ${quantity(before)}  →  ${t('Counted', 'Тоолсон')} ${quantity(after)}',
            style: txt(
              13,
              FontWeight.w700,
              issue?.field == 'quantity' ? red : ink,
            ),
          ),
          if (row['placements'] is List)
            for (final p in (row['placements'] as List).whereType<Map>())
              placement(p),
          for (final move in moves[row] ?? const <_CountShelfMove>[])
            Text(
              move.describe(w),
              style: txt(
                13,
                FontWeight.w600,
                issue?.field == 'shelf' ? red : indigo,
              ),
            ),
          if (change != null) ...[
            gap(9),
            if (change.priceChanged &&
                change.oldGross != null &&
                change.gross! < change.oldGross!)
              Text(
                t(
                  'Check the price decrease before approval.',
                  'Батлахын өмнө буурсан үнийг шалгана уу.',
                ),
                style: txt(13, FontWeight.w700, red),
              ),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: soft, borderRadius: radius(8)),
              child: Text(
                change.describe(w),
                style: txt(
                  13,
                  FontWeight.w600,
                  const {
                        'lot',
                        'price',
                        'expiry',
                        'receipt',
                      }.contains(issue?.field)
                      ? red
                      : indigo,
                ),
              ),
            ),
          ],
          if (canEdit && stock.isNotEmpty) ...[
            gap(6),
            Wrap(
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (edited) badge(t('Edited', 'Зассан'), indigo),
                if (rows.length > 1)
                  TextButton.icon(
                    key: ValueKey('exclude-count-line-$stock'),
                    onPressed: () => toggleExcluded(stock),
                    icon: const Icon(Icons.remove_circle_outline, size: 17),
                    label: Text(t('Exclude line', 'Мөр хасах')),
                  ),
                TextButton.icon(
                  key: ValueKey('edit-count-line-$stock'),
                  onPressed: () => editLine(row),
                  style: TextButton.styleFrom(
                    foregroundColor: issue == null ? indigo : red,
                  ),
                  icon: const Icon(Icons.edit_outlined, size: 18),
                  label: Text(t('Edit line', 'Мөр засах')),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget invoiceLines(WarehouseApiRow selected) => Container(
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      color: cardSurface,
      border: Border.all(color: panelEdge),
      borderRadius: radius(12),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          color: paper,
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
          child: Text(
            t('Products, lots and locations', 'Бараа, цуврал, байршил'),
            style: txt(13, FontWeight.w700),
          ),
        ),
        _countRows(
          w,
          'server-count-lines-${selected['id']}',
          [
            ...rows.indexed.where(
              (e) => issues.containsKey(_CountCorrection.stock(e.$2)),
            ),
            ...rows.indexed.where(
              (e) => !issues.containsKey(_CountCorrection.stock(e.$2)),
            ),
          ],
          lineTile,
          resetKey: (w.branch, issues.keys.join(',')),
        ),
      ],
    ),
  );

  Widget? get actions {
    if (editing && canReview) {
      return Wrap(
        alignment: WrapAlignment.end,
        spacing: 8,
        runSpacing: 8,
        children: [
          if (pending && canEdit)
            TextButton(
              onPressed: discardChanges,
              child: Text(t('Discard edits', 'Засварыг цуцлах')),
            ),
          FilledButton.icon(
            key: const ValueKey('replace-count'),
            icon: const Icon(Icons.send_outlined, size: 17),
            onPressed: invalidChanges ? null : replaceCount,
            label: Text(
              pending
                  ? t('Review correction', 'Засвар шалгах')
                  : t('Retry submission', 'Дахин илгээх'),
            ),
          ),
        ],
      );
    }
    if (canSync) {
      return OutlinedButton.icon(
        key: const ValueKey('sync-count-details'),
        icon: const Icon(Icons.sync),
        onPressed: () => decide(true, retry: true),
        label: Text(t('Check and sync changes', 'Өөрчлөлтийг шалгаж шинэчлэх')),
      );
    }
    if (!canDecide) return null;
    return Wrap(
      alignment: WrapAlignment.end,
      spacing: 10,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        OutlinedButton(
          key: const ValueKey('reject-count'),
          onPressed: () => decide(false),
          child: Text(t('Reject', 'Татгалзах')),
        ),
        FilledButton(
          key: const ValueKey('approve-count'),
          onPressed: invalidChanges ? null : () => decide(true),
          child: Text(t('Approve invoice', 'Падаан батлах')),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final selected = report;
    return _Sheet(
      title: selected == null
          ? t('Count history', 'Тооллогын түүх')
          : invoiceName(selected),
      maxWidth: 760,
      footer: actions,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(branchName, style: txt(14, FontWeight.w700, indigo)),
          gap(6),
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
          else
            reportHeader(selected),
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
          else if (selected == null) ...[
            if (receiptMessage != null)
              Text(receiptMessage!, style: txt(13, FontWeight.w600, red)),
            _countRows(w, 'server-count-reports', rows, reportTile),
          ] else ...[
            if (editing) ...[
              for (final row in correction!.omitted)
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        omittedLabel(row),
                        style: txt(13, FontWeight.w600, red),
                      ),
                    ),
                    if (canEdit)
                      TextButton(
                        onPressed: () =>
                            toggleExcluded(_CountCorrection.stock(row)),
                        child: Text(t('Undo', 'Сэргээх')),
                      ),
                  ],
                ),
              Text(
                t(
                  'Local correction · The original count stays in history.',
                  'Засварын ноорог · Анхны тооллого түүхэнд хэвээр үлдэнэ.',
                ),
                style: txt(13, FontWeight.w600, indigo),
              ),
              gap(8),
            ],
            if (issues.isNotEmpty) ...[
              Text(
                t(
                  'Check the highlighted lines below.',
                  'Доорх улаан мөрүүдийг шалгана уу.',
                ),
                style: txt(13, FontWeight.w700, red),
              ),
              gap(8),
            ],
            if (receiptMessage != null) ...[
              Text(receiptMessage!, style: txt(13, FontWeight.w600, red)),
              gap(10),
            ],
            invoiceLines(selected),
          ],
        ],
      ),
    );
  }
}
