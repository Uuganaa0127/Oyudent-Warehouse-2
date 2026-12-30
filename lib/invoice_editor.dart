part of 'main.dart';

class _InvoiceDetails extends StatefulWidget {
  const _InvoiceDetails(this.w, this.invoice, {this.editStockId});
  final Workspace w;
  final WarehouseInvoice invoice;
  // Stock Count supplies a freshly verified complete receipt, never a summary.
  final String? editStockId;
  @override
  State<_InvoiceDetails> createState() => _InvoiceDetailsState();
}

class _InvoiceDetailsState extends State<_InvoiceDetails> {
  Workspace get w => widget.w;
  String t(String en, String mn) => w.t(en, mn);
  late WarehouseInvoice doc = widget.invoice;
  late InvoiceBook book = w.invoices;
  late final site = w.branchIds[w.branch];
  late final branch = w.branch;
  late final session = w.session;
  final scroll = ScrollController();
  final search = TextEditingController();
  bool loading = false, failed = false, editing = false, busy = false;
  bool blocked = false;
  String query = '', error = '';
  Map<String, String> original = {}, changes = {};
  String version = '';
  WarehouseApiRow? order;
  TransferComparison? comparison;
  bool get dispatchPending =>
      w._checkingDispatches.contains((doc.branchId, doc.remoteId));
  bool get sendingBranch =>
      sameScope &&
      session != null &&
      w.api != null &&
      site != null &&
      doc.branchId == site &&
      doc.from == branch &&
      doc.to != branch;
  bool get needsOrder =>
      doc.returnedTransfer &&
      doc.from == branch &&
      doc.branchId == site &&
      w.api != null;

  String get draftKey => doc.transfer
      ? 'transfer-edit:${site ?? branch.name}:${doc.id}'
      : 'receipt-edit:${branch.name}:${doc.id}';
  bool get sameScope =>
      w.session == session &&
      w.branch == branch &&
      w.branchIds[branch] == site &&
      identical(w.invoices, book);
  bool get needsDetails =>
      doc.remote &&
      doc.showIncoming &&
      doc.remoteId.isNotEmpty &&
      doc.to == branch &&
      site != null &&
      w.api != null;
  bool get canEdit =>
      !doc.isNegativeStock &&
      !loading &&
      !failed &&
      !blocked &&
      doc.lines.isNotEmpty &&
      sameScope &&
      (doc.remote
          ? doc.transfer
                ? needsOrder && order != null
                : doc.canEditReceipt && doc.branchId == site
          : !w.connected && !book.hasRemote && !doc.partial);

  @override
  void initState() {
    super.initState();
    if (widget.editStockId != null) {
      if (doc.canEditReceipt &&
          canEdit &&
          doc.lines.any((line) => line.stockId == widget.editStockId)) {
        startEdit();
      } else {
        blocked = true;
        error = t(
          'Refresh the lot and reopen its receipt.',
          'Цувралыг шинэчилж, падаанаа дахин нээнэ үү.',
        );
      }
      return;
    }
    // Resolve even apparently complete summary lines. They may contain today's
    // balance instead of the original quantity or omit other lots.
    if (needsDetails || needsOrder) {
      loading = true;
      unawaited(load());
    } else if (_TransferStage.of(doc)?.dispatched == true) {
      unawaited(checkTransfer());
    }
  }

  Future<void> dispatch({bool checkOnly = false}) async {
    if (busy || !sendingBranch || w.invoicesBusy || w.onlineBusy || w.sending) {
      return;
    }
    final receiver = w.branchIds[doc.to];
    final sender = site!;
    final key = (sender, doc.remoteId);
    if (receiver == null || receiver == sender) {
      setState(
        () => error = t(
          'Select both branches before dispatch.',
          'Илгээх болон хүлээн авах салбарыг сонгоно уу.',
        ),
      );
      return;
    }
    final service = w.api!;
    bool active() =>
        mounted &&
        w.session == session &&
        w.api == service &&
        w.branch == branch &&
        w.branchIds[branch] == sender &&
        w.branchIds[doc.to] == receiver;
    if (!checkOnly && (dispatchPending || !_canShipOrder(session!.access))) {
      return;
    }
    setState(() {
      busy = true;
      error = '';
    });
    try {
      if (!checkOnly) {
        Future<TransferDispatch> readOrder(List<ConnectedBranch> directory) =>
            book.reviewDispatch(
              doc,
              api: service,
              sender: sender,
              receiver: receiver,
              directory: directory,
            );
        final reviewed = await readOrder(w.branchChoices);
        if (!mounted || !active() || !sameScope) return;
        if (!await _confirmDispatch(context, w, reviewed) ||
            !mounted ||
            !active()) {
          return;
        }
        await _savingOnline(
          context,
          w,
          (source) async {
            if (source.scope != sender ||
                !sameScope ||
                w.invoicesBusy ||
                dispatchPending) {
              throw _refreshNeeded;
            }
            final directory = await ConnectedWarehouse(service).branchChoices();
            if (!active() ||
                !sameScope ||
                !directory.any((b) => b.id == sender && b.branch == branch)) {
              throw _refreshNeeded;
            }
            final stocks = await service.stocks(sender);
            reviewed.checkStock(stocks);
            reviewed.ensureUnchanged(await readOrder(directory));
            if (!active() ||
                !sameScope ||
                source != w.remote ||
                w.onlineBusy ||
                w.invoicesBusy) {
              throw _refreshNeeded;
            }
            w._checkingDispatches.add(key);
            try {
              await service.shipTransfer(doc.remoteId);
            } on InvoiceSignInExpired {
              rethrow;
            } on WarehouseApiException catch (e) {
              if (!e.uncertain) {
                w._checkingDispatches.remove(key);
                rethrow;
              }
              // A lost response can follow a committed stock transaction.
            } on Exception {
              // Read the server state below. Never replay the POST.
            }
          },
          progressMessage: t(
            'Checking stock and dispatching…',
            'Үлдэгдэл шалгаж, зарлага гаргаж байна…',
          ),
        );
      }
      if (!active()) return;
      final previous = w.invoices;
      await w.refreshOnline(waitForInvoices: true);
      if (!active()) return;
      final fresh = w.invoices
          .transfers(branch)
          .where(
            (item) =>
                item.remoteId == key.$2 &&
                item.branchId == sender &&
                item.from == branch &&
                item.to == doc.to,
          )
          .singleOrNull;
      if (identical(previous, w.invoices) ||
          fresh == null ||
          _TransferStage.of(fresh)?.dispatched != true) {
        setState(() {
          error = t(
            'Dispatch unverified. Check this invoice in POS before taking any further action.',
            'Зарлага баталгаажаагүй. Дахин үйлдэл хийхээс өмнө POS дээр падааныг шалгана уу.',
          );
          book = w.invoices;
        });
        return;
      }
      w._checkingDispatches.remove(key);
      setState(() {
        book = w.invoices;
        doc = fresh;
        comparison = null;
      });
      await checkTransfer();
      if (mounted &&
          active() &&
          sameScope &&
          comparison?.outcome == TransferOutcome.inTransit) {
        _warehouseSuccess(
          context,
          t('Dispatched · In transit', 'Зарлага гарлаа · Замд яваа'),
        );
      } else if (mounted &&
          active() &&
          sameScope &&
          comparison?.outcome == TransferOutcome.matched) {
        _warehouseSuccess(
          context,
          t(
            'Dispatched · Receipt verified',
            'Зарлага гарч, орлого баталгаажлаа',
          ),
        );
      }
    } on InvoiceSignInExpired {
      if (w.session == session) w.signOut();
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (active()) {
        setState(
          () => error = e is WarehouseApiException
              ? e.message(w.mn)
              : t(
                  'Could not verify this transfer. Refresh and check the order in POS.',
                  'Шилжүүлгийг баталгаажуулж чадсангүй. Шинэчилж, POS дээр захиалгыг шалгана уу.',
                ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  // Reused when the same count is sent again after a lost reply.
  String receiptRequest = '';
  bool get canReceive =>
      sameScope &&
      session != null &&
      w.api != null &&
      doc.to == branch &&
      doc.from != branch &&
      comparison?.server?.inTransit == true &&
      _canReceiveTransfer(session!.access);

  Future<void> receive() async {
    final transfer = comparison?.server;
    if (busy || !canReceive || transfer == null || w.onlineBusy) return;
    final service = w.api!;
    bool active() =>
        mounted && w.session == session && w.api == service && sameSite;
    final count = await showDialog<_TransferCount>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _TransferReceiveDialog(w, doc.number, transfer),
    );
    if (count == null || !active()) return;
    setState(() {
      busy = true;
      error = '';
    });
    try {
      if (receiptRequest.isEmpty) receiptRequest = newRecordId();
      String problem = '';
      try {
        await service.receiveTransfer(
          doc.remoteId,
          requestId: receiptRequest,
          receiver: count.receiver,
          lines: count.lines,
        );
      } on InvoiceSignInExpired {
        rethrow;
      } on WarehouseApiException catch (e) {
        problem = e.uncertain
            ? t(
                'Result unconfirmed. Sending the count again cannot add stock twice.',
                'Үр дүн тодорхойгүй. Дахин илгээхэд орлого давхардахгүй.',
              )
            : e.message(w.mn);
      } on Exception {
        problem = t(
          'Result unconfirmed. Sending the count again cannot add stock twice.',
          'Үр дүн тодорхойгүй. Дахин илгээхэд орлого давхардахгүй.',
        );
      }
      // Always show what the server saved, also after a lost reply.
      await w.refreshOnline(waitForInvoices: true);
      if (!active()) return;
      final fresh = w.invoices
          .transfers(branch)
          .where(
            (item) =>
                item.remoteId == doc.remoteId && item.branchId == doc.branchId,
          )
          .singleOrNull;
      setState(() {
        book = w.invoices;
        if (fresh != null) doc = fresh;
        comparison = null;
      });
      await checkTransfer();
      if (!mounted || !active()) return;
      final saved = comparison?.server;
      if (saved != null && !saved.inTransit) {
        _warehouseSuccess(
          context,
          saved.state == 'DIFFERENT'
              ? t(
                  'Received · Difference recorded',
                  'Хүлээн авлаа · Зөрүү бүртгэгдлээ',
                )
              : t('Received · Stock updated', 'Хүлээн авлаа · Үлдэгдэлд орлоо'),
        );
      } else if (problem.isNotEmpty) {
        setState(() => error = problem);
      }
    } on InvoiceSignInExpired {
      if (w.session == session) w.signOut();
      if (mounted) Navigator.pop(context);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  bool get sameSite => w.branch == branch && w.branchIds[branch] == site;

  Future<void> checkTransfer() async {
    final api = w.api;
    if (api == null || !sameScope) {
      comparison = TransferComparison.unavailable;
      return;
    }
    try {
      final result = await book.compareTransfer(
        doc,
        api: api,
        branchIds: Map.of(w.branchIds),
      );
      if (mounted) {
        setState(
          () =>
              comparison = sameScope ? result : TransferComparison.unavailable,
        );
      }
    } on InvoiceSignInExpired {
      if (sameScope) w.signOut();
      if (mounted) Navigator.pop(context);
    }
  }

  @override
  void dispose() {
    search.dispose();
    scroll.dispose();
    super.dispose();
  }

  Future<void> load() async {
    try {
      if (needsOrder) {
        final data = await w.api!.orderDetails(site!, doc.remoteId);
        if (!mounted || !sameScope) return;
        final result = doc.resolveReturnedOrder(data, w.book);
        // Ensure every required POS identity and amount is available.
        returnedTransferPayload(
          invoice: result,
          branchId: site!,
          order: data,
          revision: ReceiptRevision.parse(
            result,
            ReceiptRevision.fields(result),
          ),
        );
        setState(() {
          order = data;
          doc = result;
          failed = loading = false;
        });
        return;
      }
      final result = await book.loadReceiptDetails(
        doc,
        api: w.api!,
        branchId: site!,
        catalog: w.book,
      );
      if (!mounted || !sameScope) return;
      setState(() {
        doc = result;
        failed = false;
        loading = false;
      });
      w.changedView();
    } on InvoiceSignInExpired {
      if (sameScope) w.signOut();
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted && sameScope) {
        setState(() {
          failed = true;
          loading = false;
        });
      }
    } finally {
      if (mounted && loading && !sameScope) {
        setState(() {
          loading = false;
          failed = true;
        });
      }
    }
  }

  void startEdit() {
    if (!canEdit) return;
    version = order == null
        ? receiptVersion(doc)
        : sha256.convert(utf8.encode(jsonEncode(order))).toString();
    original = ReceiptRevision.fields(doc);
    final saved = w.drafts[draftKey];
    final restore =
        saved is Map && saved['version'] == version && saved['fields'] is Map;
    changes = restore ? Map<String, String>.from(saved['fields']) : {};
    // Earlier builds allowed editing supplier costs. Never apply an invisible
    // draft edit when saving a receipt. Transfers still have a unit price.
    if (!doc.transfer && changes.keys.any((key) => key.startsWith('cost-'))) {
      changes.removeWhere((key, _) => key.startsWith('cost-'));
      saveChanges();
    }
    setState(() {
      error = changes.isNotEmpty
          ? t('Unfinished edits restored.', 'Дутуу засварыг сэргээв.')
          : saved != null && !restore
          ? t(
              'The invoice changed. Showing current values.',
              'Падаан өөрчлөгдсөн тул шинэ утгыг харуулж байна.',
            )
          : '';
      query = '';
      search.clear();
      editing = true;
    });
    if (scroll.hasClients) scroll.jumpTo(0);
  }

  void update(String key, String value) {
    if (!sameScope || busy) return;
    if (value == original[key]) {
      changes.remove(key);
    } else {
      changes[key] = value;
    }
    saveChanges();
    if (error.isNotEmpty) setState(() => error = '');
  }

  void saveChanges() {
    w.saveDraft(
      draftKey,
      changes.isEmpty ? null : {'version': version, 'fields': Map.of(changes)},
    );
  }

  Future<bool> confirm({String? transferSummary}) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(
            doc.transfer
                ? t('Update this transfer?', 'Шилжүүлгийг засах уу?')
                : t('Update this invoice?', 'Падаан засах уу?'),
          ),
          content: Text(
            transferSummary ??
                t(
                  'Save changes to ${doc.number} in ${w.branchName}? This can change the recorded stock for the existing receipt.',
                  '${w.branchName} салбарын ${doc.number} падааны засварыг хадгалах уу? Орлогод авсан барааны үлдэгдэл өөрчлөгдөж болно.',
                ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(t('Cancel', 'Болих')),
            ),
            FilledButton(
              key: const ValueKey('confirm-edit-receipt'),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(
                doc.transfer
                    ? t('Update transfer', 'Шинэчлэх')
                    : t('Update invoice', 'Шинэчлэх'),
              ),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> save() async {
    if (busy || blocked || !editing) return;
    if (!canEdit) {
      setState(
        () => error = t(
          'Close and reopen this invoice to refresh it.',
          'Падааныг хааж дахин нээнэ үү.',
        ),
      );
      return;
    }
    if (changes.isEmpty) {
      setState(
        () => error = t('No changes to save.', 'Өөрчлөлт оруулаагүй байна.'),
      );
      return;
    }
    setState(() {
      busy = true;
      error = '';
    });
    bool submitted = false, saved = false;
    try {
      final revision = ReceiptRevision.parse(doc, {...original, ...changes});
      if (doc.transfer) {
        final payload = doc.remote
            ? returnedTransferPayload(
                invoice: doc,
                branchId: site!,
                order: order!,
                revision: revision,
              )
            : null;
        final total =
            payload?['total'] as num? ??
            revision.lines.fold<num>(
              0,
              (v, row) => v + row.quantity * row.cost,
            );
        final details =
            '${_InvoiceDisplay(context, w).party(doc)}\n${revision.number} · ${date(revision.time)} · ${_invoiceMagnitude(total)} MNT';
        final message = doc.remote
            ? t(
                'Save this returned order in POS?',
                'Буцаагдсан захиалгыг POS-д хадгалах уу?',
              )
            : t(
                'This updates both branches in the demo.',
                'Демо горимын хоёр салбарын үлдэгдэл шинэчлэгдэнэ.',
              );
        if (!await confirm(transferSummary: '$details\n\n$message') ||
            !mounted ||
            !sameScope) {
          return;
        }
        if (payload != null) {
          await _savingOnline(context, w, (source) async {
            if (source.scope != site || !sameScope) throw _refreshNeeded;
            final fresh = await source.api.orderDetails(site!, doc.remoteId);
            if (!mounted || !sameScope || source != w.remote) {
              throw _refreshNeeded;
            }
            if (jsonEncode(fresh) != jsonEncode(order)) {
              blocked = true;
              throw const ReceiptEditError(
                'The POS order changed. Reopen it to review the latest values.',
                'POS захиалга өөрчлөгдсөн тул дахин нээнэ үү.',
              );
            }
            submitted = true;
            await source.api.updateReturnedTransfer(
              site!,
              doc.remoteId,
              payload,
            );
            saved = true;
          });
          if (!sameScope) return;
          w.saveDraft(draftKey, null);
          await w.refreshOnline();
        } else {
          final result = editLocalTransfer(
            stock: w.book,
            invoices: book,
            invoice: doc,
            revision: revision,
          );
          w.saveDraft(draftKey, null);
          w.book = result.stock;
          w.invoices = result.invoices;
          w.commit();
          saved = true;
        }
      } else if (doc.remote) {
        final payload = revision.payload(doc, site!);
        if (!await confirm() || !mounted || !sameScope) return;
        await _savingOnline(context, w, (source) async {
          if (source.scope != site || !sameScope) throw _refreshNeeded;
          final latest = await book.loadReceiptDetails(
            doc,
            api: source.api,
            branchId: source.scope,
            catalog: w.book,
          );
          if (!mounted || !sameScope || source != w.remote) {
            throw _refreshNeeded;
          }
          doc = latest;
          w.changedView();
          if (!latest.canEditReceipt || receiptVersion(latest) != version) {
            blocked = true;
            throw const ReceiptEditError(
              'This invoice changed. Reopen it before editing.',
              'Падаан өөрчлөгдсөн байна. Хааж дахин нээнэ үү.',
            );
          }
          submitted = true;
          await source.api.saveReceipt(site!, payload);
          saved = true;
        });
        if (!sameScope) return;
        w.saveDraft(draftKey, null);
        await w.refreshOnline();
      } else {
        final result = editLocalReceipt(
          stock: w.book,
          invoices: book,
          invoice: doc,
          number: revision.number,
          time: revision.time,
          lines: [
            for (final row in revision.lines)
              (
                quantity: row.quantity.toInt(),
                price: row.cost.toInt(),
                lot: row.lot,
                expiry: row.expiry,
              ),
          ],
        );
        w.saveDraft(draftKey, null);
        w.book = result.stock;
        w.invoices = result.invoices;
        w.commit();
        saved = true;
      }
      if (!mounted) return;
      final message = w.onlineError.isEmpty
          ? t(
              'Invoice ${revision.number} updated',
              '${revision.number} падаан шинэчлэгдлээ',
            )
          : t(
              'Invoice saved. Refresh the branch to load its current stock.',
              'Падаан хадгалагдлаа. Салбарын үлдэгдлийг шинэчилнэ үү.',
            );
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
      Navigator.pop(context);
    } on InvoiceSignInExpired {
      if (sameScope) w.signOut();
      if (mounted) Navigator.pop(context);
    } on ReceiptEditError catch (e) {
      error = t(e.en, e.mn);
    } on ArgumentError catch (e) {
      error = t(
        e.message.toString(),
        e.message == InvoiceBook.duplicateReceipt
            ? 'Падааны дугаар давхардсан байна.'
            : 'Мөрийн тоо хэмжээ, цуврал болон дараагийн хөдөлгөөнийг шалгана уу.',
      );
    } catch (e) {
      blocked =
          saved || (submitted && (e is! WarehouseApiException || e.uncertain));
      error = e is WarehouseApiException
          ? e.message(w.mn)
          : submitted
          ? _submissionError(w, e)
          : t(
              'Could not verify the invoice. No changes sent.',
              'Падааныг шалгаж чадсангүй. Өөрчлөлт илгээгээгүй.',
            );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget field(String key, String name, {bool amount = false}) {
    final fieldKey = ValueKey('edit-receipt-$key');
    final value = changes[key] ?? original[key] ?? '';
    if (key == 'date' || key.startsWith('expiry-')) {
      return _DateInput(
        w: w,
        inputKey: fieldKey,
        label: name,
        value: value,
        enabled: !busy && !blocked,
        optional: key.startsWith('expiry-'),
        onChanged: (text) => update(key, text),
      );
    }
    return TextFormField(
      key: fieldKey,
      initialValue: value,
      enabled: !busy && !blocked,
      keyboardType: amount
          ? TextInputType.numberWithOptions(decimal: doc.remote)
          : TextInputType.text,
      onChanged: (value) => update(key, value),
      decoration: InputDecoration(
        labelText: name,
        isDense: true,
        floatingLabelBehavior: FloatingLabelBehavior.always,
      ),
    );
  }

  Widget grid(List<Widget> fields) => LayoutBuilder(
    builder: (_, box) {
      final cols = box.maxWidth < 330
          ? 1
          : box.maxWidth >= 625 && fields.length == 3
          ? 3
          : 2;
      return Wrap(
        spacing: 12,
        runSpacing: 16,
        children: [
          for (final f in fields)
            SizedBox(width: (box.maxWidth - 12 * (cols - 1)) / cols, child: f),
        ],
      );
    },
  );

  Widget rowCard(InvoiceLine row, int i) {
    final qty = row.originalQuantity ?? row.quantity;
    final price = row.unitCost ?? row.price;
    final item = row.itemId.isEmpty || doc.remote
        ? null
        : w.book.items.where((it) => it.id == row.itemId).firstOrNull;
    final meta = [
      if (row.brand.isNotEmpty) row.brand,
      if (row.ref.isNotEmpty) 'REF ${row.ref}',
      if (row.lot.isEmpty && row.barcode.isNotEmpty && row.barcode != row.ref)
        row.barcode,
      if (row.warehouseId.isNotEmpty)
        w.remote?.warehouseLabel(row.warehouseId) ?? row.warehouseId,
      if (row.sourceShelf.isNotEmpty)
        '${t("From", "Эхлэл")} ${row.sourceShelf}',
      if (row.shelf.isNotEmpty) '${t("Shelf", "Тавиур")} ${row.shelf}',
      if ((!editing || doc.transfer) && row.lot.isNotEmpty) 'LOT ${row.lot}',
      if ((!editing || doc.transfer) && row.expiry != null)
        '${t("Expiry", "Дуусах")} ${date(row.expiry)}',
    ];
    return Container(
      key: ValueKey('invoice-line-$i'),
      padding: const EdgeInsets.symmetric(vertical: 15),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: line)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                constraints: const BoxConstraints(minWidth: 27),
                padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 6),
                decoration: BoxDecoration(color: soft, borderRadius: radius(7)),
                child: Text(
                  '${i + 1}',
                  textAlign: TextAlign.center,
                  style: txt(12, FontWeight.w700, indigo),
                ),
              ),
              gap(10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      row.name.isNotEmpty
                          ? row.name
                          : t(
                              'Product ${row.productId}',
                              'Бараа ${row.productId}',
                            ),
                      style: txt(15, FontWeight.w700, ink),
                    ),
                    gap(4),
                    Text(
                      row.variant.isNotEmpty
                          ? row.variant
                          : row.variantId.isNotEmpty
                          ? t(
                              'Variant ${row.variantId}',
                              'Хувилбар ${row.variantId}',
                            )
                          : t('Variant unavailable', 'Хувилбар тодорхойгүй'),
                      style: txt(14, FontWeight.w600, indigo),
                    ),
                    if (meta.isNotEmpty) ...[
                      gap(5),
                      Text(
                        meta.join('  ·  '),
                        style: txt(12, FontWeight.w500, muted),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          if (editing) ...[
            gap(18),
            grid([
              field(
                'quantity-$i',
                doc.transfer
                    ? t('Transfer quantity', 'Шилжүүлэх тоо')
                    : t('Received quantity', 'Орлогын тоо'),
                amount: true,
              ),
              if (doc.transfer)
                field(
                  'cost-$i',
                  t('Unit price · MNT', 'Нэгж үнэ · MNT'),
                  amount: true,
                )
              else ...[
                field('lot-$i', w.barcodeLotLabel),
                field('expiry-$i', t('Expiry date', 'Дуусах огноо')),
              ],
            ]),
            if (doc.remote && !doc.transfer) ...[
              gap(16),
              grid([
                field(
                  'net-$i',
                  t('Sale excl. VAT · MNT', 'НӨАТ-гүй үнэ · MNT'),
                  amount: true,
                ),
                field(
                  'gross-$i',
                  t('Sale incl. VAT · MNT', 'НӨАТ-тай үнэ · MNT'),
                  amount: true,
                ),
              ]),
            ],
          ] else ...[
            gap(10),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 12,
              runSpacing: 4,
              children: [
                if (doc.isNegativeStock)
                  Text(
                    '${t("Balance", "Үлдэгдэл")}  ${row.stockBalance == null ? "-" : _invoiceMagnitude(row.stockBalance!)} ${catalogTitle("unit", row.unit, w.mn)}',
                    style: txt(13, FontWeight.w700, amber),
                  )
                else if (doc.transfer) ...[
                  Text(
                    '${_invoiceMagnitude(qty)} ${catalogTitle("unit", row.unit, w.mn)}  ×  ${row.priceUnavailable ? "—" : _invoiceMagnitude(price)} MNT',
                    style: txt(13, FontWeight.w500, ink),
                  ),
                  Text(
                    row.priceUnavailable
                        ? '— MNT'
                        : '${_invoiceMagnitude(row.unitCost == null ? row.total : price * qty)} MNT',
                    style: txt(14, FontWeight.w800, ink),
                  ),
                ] else ...[
                  Text(
                    '${t("Received quantity", "Орлогын тоо")}  ${_invoiceMagnitude(qty)} ${catalogTitle("unit", row.unit, w.mn)}',
                    style: txt(13, FontWeight.w600, ink),
                  ),
                  if (row.netUnitPrice != null)
                    Text(
                      '${t("Sale excl. VAT", "НӨАТ-гүй үнэ")}  ${_invoiceMagnitude(row.netUnitPrice!)} MNT',
                      style: txt(13, FontWeight.w500, ink),
                    ),
                  if (row.grossUnitPrice != null)
                    Text(
                      '${t("Sale incl. VAT", "НӨАТ-тай үнэ")}  ${_invoiceMagnitude(row.grossUnitPrice!)} MNT',
                      style: txt(13, FontWeight.w500, ink),
                    ),
                ],
              ],
            ),
            if (item != null)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () =>
                      showBarcodeLabel(context, w, item.spec, item: item),
                  icon: const Icon(Icons.print_outlined, size: 17),
                  label: Text(
                    item.ref != row.ref ||
                            (row.barcode.isNotEmpty &&
                                item.spec.barcode != row.barcode)
                        ? t('Print current label', 'Одоогийн шошгыг хэвлэх')
                        : t('Print label', 'Шошго хэвлэх'),
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget summary() {
    final display = _InvoiceDisplay(context, w);
    final stage = _TransferStage.of(doc);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        gap(15),
        label(display.party(doc), size: 16, weight: FontWeight.w700, lines: 3),
        if (stage == null || !doc.missingDate) ...[
          gap(4),
          label(
            [
              if (!doc.missingDate) date(doc.time),
              if (stage != null && doc.hasInvoiceDate) _transferAge(w, doc),
              if (stage == null || editing) display.status(doc),
              if (!doc.transfer) display.branch(doc.to),
            ].where((s) => s.isNotEmpty).join('  ·  '),
            color: muted,
            lines: 2,
          ),
        ],
        if (doc.note.isNotEmpty) ...[
          gap(8),
          Text(doc.note, style: txt(13, FontWeight.w400, muted)),
        ],
        if (editing) ...[
          if (widget.editStockId != null) ...[
            gap(10),
            Text(
              t(
                'You are editing the original receipt. After saving, recount any changed lots in your count draft.',
                'Эх падааныг засаж байна. Хадгалсны дараа тооллогын ноорогт байгаа өөрчлөгдсөн цувралуудыг дахин тоолно уу.',
              ),
              style: txt(13, FontWeight.w500, indigo),
            ),
          ],
          if (doc.remote &&
              !doc.transfer &&
              doc.lines.any(
                (l) => l.netUnitPrice == null || l.grossUnitPrice == null,
              )) ...[
            gap(10),
            Text(
              t(
                'Enter missing sale prices before saving. Check both VAT amounts.',
                'Дутуу зарах үнийг оруулж, НӨАТ-тай болон НӨАТ-гүй үнийг шалгана уу.',
              ),
              style: txt(13, FontWeight.w500, amber),
            ),
          ],
          gap(18),
          grid([
            field('number', t('Invoice number', 'Падааны дугаар')),
            field('date', t('Invoice date', 'Падааны огноо')),
          ]),
        ],
        gap(13),
        if (loading) ...[
          const LinearProgressIndicator(),
          gap(8),
          label(
            t('Loading invoice products…', 'Падааны барааг татаж байна…'),
            color: muted,
          ),
        ] else if (failed) ...[
          Text(
            t(
              'Could not load the complete invoice. Only previously loaded lines are shown.',
              'Бүх мөрийг татаж чадсангүй. Өмнө татсан мөрүүдийг харуулж байна.',
            ),
            style: txt(13, FontWeight.w500, amber),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const ValueKey('retry-invoice-details'),
              onPressed: sameScope
                  ? () {
                      setState(() => loading = true);
                      unawaited(load());
                    }
                  : null,
              icon: const Icon(Icons.refresh_rounded),
              label: Text(t('Retry', 'Дахин оролдох')),
            ),
          ),
        ] else if (stage != null && !editing) ...[
          if (stage.awaitingDispatch &&
              !dispatchPending &&
              doc.selectedTransferLots &&
              !doc.transferLotsSupported)
            Text(
              t(
                'The order keeps the selected lot and expiry. Update the server before dispatching from Warehouse or POS.',
                'Сонгосон цуврал, хугацаа захиалгад хадгалагдсан. Агуулах эсвэл POS-оос зарлага гаргахын өмнө серверээ шинэчилнэ үү.',
              ),
              style: txt(14, FontWeight.w700, amber),
            )
          else if (stage.awaitingDispatch && dispatchPending)
            Text(
              t(
                'Waiting for dispatch confirmation. Check the status before taking any other action.',
                'Зарлагын баталгаажуулалт хүлээгдэж байна. Дараагийн үйлдлээс өмнө төлөв шалгана уу.',
              ),
              style: txt(14, FontWeight.w700, amber),
            )
          else
            stage.notice(w, doc),
          if (stage.awaitingDispatch || stage.dispatched)
            _TransferTrackingPanel(
              w: w,
              stage: stage,
              comparison: sameScope
                  ? comparison
                  : TransferComparison.unavailable,
            ),
          if (canReceive)
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.icon(
                key: const ValueKey('transfer-receive'),
                onPressed: busy ? null : receive,
                icon: const Icon(Icons.fact_check_outlined, size: 18),
                label: Text(t('Count and receive', 'Тоолж хүлээн авах')),
              ),
            ),
          if (stage.awaitingDispatch && sendingBranch) ...[
            if (!_canShipOrder(session!.access))
              Text(
                t(
                  'Dispatch requires the Зарлага гаргах permission.',
                  'Зарлага гаргах эрх шаардлагатай.',
                ),
                style: txt(13, FontWeight.w600, amber),
              ),
            Wrap(
              spacing: 10,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (dispatchPending)
                  OutlinedButton.icon(
                    key: const ValueKey('transfer-check-status'),
                    onPressed: busy ? null : () => dispatch(checkOnly: true),
                    icon: const Icon(Icons.refresh, size: 18),
                    label: Text(t('Check status', 'Төлөв шалгах')),
                  )
                else if (_canShipOrder(session!.access) &&
                    transferReceiptId(doc.remoteId) != null)
                  FilledButton.icon(
                    key: const ValueKey('transfer-dispatch'),
                    onPressed: busy ? null : () => dispatch(),
                    icon: const Icon(Icons.local_shipping_outlined, size: 18),
                    label: Text(t('Review dispatch', 'Зарлага гаргах')),
                  ),
                if (!dispatchPending &&
                    (!doc.selectedTransferLots || doc.transferLotsSupported))
                  TextButton.icon(
                    key: const ValueKey('transfer-pos-help'),
                    onPressed: busy
                        ? null
                        : () => _showPosDispatch(context, w, doc),
                    icon: const Icon(Icons.help_outline_rounded, size: 18),
                    label: Text(
                      t('Where in POS?', 'POS-оос хэрхэн гаргах вэ?'),
                    ),
                  ),
              ],
            ),
          ],
        ] else if (doc.generatedTransferReceipt ||
            doc.remote && doc.transfer && doc.showIncoming)
          Text(
            t(
              'This receipt was created from an internal transfer. Open Transfers to check the sending order.',
              'Энэ орлого дотоод шилжүүлгээс үүссэн. Илгээсэн захиалгыг Шилжүүлэг хэсгээс шалгана уу.',
            ),
            style: txt(13, FontWeight.w500, muted),
          )
        else if (doc.isNegativeStock)
          Text(
            t(
              'POS created this read-only lot with zero units before a supplier receipt was available.',
              'Орлогын падаан бүртгэгдээгүй үед POS тэг үлдэгдэлтэй цуврал үүсгэсэн. Зөвхөн харах боломжтой.',
            ),
            style: txt(13, FontWeight.w500, muted),
          )
        else if (doc.partial ||
            doc.lines.isEmpty ||
            doc.remote && !doc.transfer && !canEdit && !editing)
          Text(
            t(
              'Some original receipt details are unavailable. This invoice is read-only.',
              'Анхны мэдээлэл дутуу тул энэ падааныг зөвхөн харах боломжтой.',
            ),
            style: txt(13, FontWeight.w500, amber),
          ),
        if (doc.lines.isNotEmpty) ...[
          gap(8),
          label(
            t(
              doc.lines.length == 1
                  ? 'Products · 1 line'
                  : 'Products · ${doc.lines.length} lines',
              'Бараа · ${doc.lines.length} мөр',
            ),
            size: 13,
            color: muted,
            weight: FontWeight.w700,
          ),
          if (doc.lines.length > 1 && !editing) ...[
            gap(10),
            TextField(
              key: const ValueKey('search-invoice-products'),
              controller: search,
              onChanged: (s) => setState(() => query = s.trim().toLowerCase()),
              decoration: InputDecoration(
                prefixIcon: ProductScanButton(
                  w: w,
                  key: const ValueKey('scan-invoice-products'),
                  onCode: (code) {
                    search.text = code;
                    setState(() => query = code.trim().toLowerCase());
                  },
                ),
                hintText: t(
                  'Product, variant, REF or lot',
                  'Бараа, хувилбар, REF, цуврал',
                ),
                isDense: true,
              ),
            ),
          ],
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final compact = size.width < 560;
    final pad = compact ? 14.0 : 22.0;
    // Bring the selected lot to the first page without renumbering fields or
    // reordering the original invoice payload.
    final target = editing ? widget.editStockId : null;
    final visible = [
      if (target != null)
        for (final pair in doc.lines.indexed)
          if (pair.$2.stockId == target) pair,
      for (final pair in doc.lines.indexed)
        if (pair.$2.stockId != target &&
            (query.isEmpty || pair.$2.search.toLowerCase().contains(query)))
          pair,
    ];
    return PopScope(
      canPop: !busy,
      child: Dialog(
        insetPadding: EdgeInsets.all(compact ? 8 : 26),
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 780, maxHeight: 810),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(pad, 8, 6, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: label(
                        editing
                            ? doc.transfer
                                  ? t('Edit transfer', 'Шилжүүлэг засах')
                                  : t('Edit invoice', 'Падаан засах')
                            : doc.number.isEmpty
                            ? '—'
                            : doc.number,
                        size: 19,
                        weight: FontWeight.w800,
                        lines: 2,
                      ),
                    ),
                    if (!editing && canEdit)
                      TextButton.icon(
                        key: ValueKey(
                          doc.transfer ? 'edit-transfer' : 'edit-receipt',
                        ),
                        onPressed: startEdit,
                        icon: const Icon(Icons.edit_outlined, size: 18),
                        label: Text(
                          compact
                              ? t('Edit', 'Засах')
                              : doc.transfer
                              ? t('Edit transfer', 'Шилжүүлэг засах')
                              : t('Edit invoice', 'Падаан засах'),
                        ),
                      ),
                    IconButton(
                      tooltip: MaterialLocalizations.of(context)
                          .closeButtonTooltip,
                      onPressed: busy ? null : () => Navigator.pop(context),
                      icon: Icon(Icons.close_rounded, color: muted),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: line),
              if (busy && !editing && ModalRoute.isCurrentOf(context) == true)
                const LinearProgressIndicator(),
              Expanded(
                child: WarehousePages(
                  w: w,
                  id: 'invoice-lines',
                  rows: visible,
                  resetKey: (doc.id, query, editing),
                  bounded: true,
                  scrollController: scroll,
                  builder: (page) => ListView.builder(
                    controller: scroll,
                    padding: EdgeInsets.symmetric(horizontal: pad),
                    itemCount:
                        1 +
                        page.length +
                        (query.isNotEmpty && page.isEmpty ? 1 : 0),
                    itemBuilder: (c, index) {
                      if (index == 0) return summary();
                      if (page.isEmpty) {
                        return Padding(
                          padding: const EdgeInsets.all(18),
                          child: Text(
                            t('No matching products.', 'Тохирох бараа алга.'),
                          ),
                        );
                      }
                      final (i, row) = page[index - 1];
                      return rowCard(row, i);
                    },
                  ),
                ),
              ),
              if (error.isNotEmpty)
                Padding(
                  padding: EdgeInsets.fromLTRB(pad, 8, pad, 0),
                  child: Text(
                    error,
                    style: txt(13, FontWeight.w600, red),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              if (editing || doc.lines.isNotEmpty)
                Padding(
                  padding: EdgeInsets.fromLTRB(pad, 10, pad, 12),
                  child: editing
                      ? Wrap(
                          alignment: WrapAlignment.end,
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            TextButton(
                              key: const ValueKey('discard-receipt-edits'),
                              onPressed: busy
                                  ? null
                                  : () {
                                      if (sameScope) {
                                        w.saveDraft(draftKey, null);
                                      }
                                      if (blocked) {
                                        Navigator.pop(context);
                                        return;
                                      }
                                      setState(() {
                                        editing = false;
                                        error = '';
                                        changes.clear();
                                      });
                                    },
                              child: Text(t('Discard edits', 'Болих')),
                            ),
                            FilledButton(
                              key: const ValueKey('save-edited-receipt'),
                              onPressed: busy || blocked ? null : save,
                              child: Text(t('Save changes', 'Хадгалах')),
                            ),
                          ],
                        )
                      : Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          spacing: 12,
                          runSpacing: 5,
                          children: [
                            label(
                              doc.isNegativeStock
                                  ? _invoiceUnits(w, doc)
                                  : t(
                                      '${_invoiceQuantity(doc)} units',
                                      '${_invoiceQuantity(doc)} ширхэг',
                                    ),
                              color: muted,
                            ),
                            if (doc.transfer)
                              label(
                                _transferTotal(doc),
                                size: 17,
                                weight: FontWeight.w800,
                              ),
                          ],
                        ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
