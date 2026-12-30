part of 'main.dart';

String _transferAge(Workspace w, WarehouseInvoice doc) {
  final now = DateTime.now(), day = doc.time;
  final days = DateTime.utc(
    now.year,
    now.month,
    now.day,
  ).difference(DateTime.utc(day.year, day.month, day.day)).inDays;
  return switch (days) {
    0 => w.t('Dated today', 'Өнөөдрийн огноотой'),
    1 => w.t('Dated yesterday', 'Өчигдрийн огноотой'),
    < 0 => w.t('Future invoice date', 'Падааны огноо ирээдүйд байна'),
    _ => w.t(
      '$days days since invoice date',
      'Падааны огнооноос хойш $days хоног',
    ),
  };
}

class _TransferTrackingPanel extends StatelessWidget {
  const _TransferTrackingPanel({
    required this.w,
    required this.stage,
    required this.comparison,
  });

  final Workspace w;
  final _TransferStage stage;
  final TransferComparison? comparison;

  @override
  Widget build(BuildContext context) {
    final t = w.t;
    final result = comparison;
    final matched = result?.outcome == TransferOutcome.matched;
    final different = result?.outcome == TransferOutcome.different;
    final server = result?.server;
    final labels = [
      t('Created', 'Үүссэн'),
      t('Dispatch', 'Илгээх'),
      stage == _TransferStage.delivered
          ? t('Delivered', 'Хүргэгдсэн')
          : t('In transit', 'Тээвэрт'),
      t('Receipt check', 'Орлого шалгах'),
    ];
    final done = (Icons.check_circle_rounded, _TransferStage.delivered.color);
    final waiting = (Icons.schedule_rounded, _TransferStage.pending.color);
    final inactive = (
      Icons.radio_button_unchecked,
      _TransferStage.unavailable.color,
    );
    final steps = [
      done,
      stage.dispatched ? done : waiting,
      if (!stage.dispatched)
        inactive
      else if (stage == _TransferStage.delivered)
        done
      else
        (Icons.local_shipping_rounded, stage.color),
      if (!stage.dispatched)
        inactive
      else if (matched)
        done
      else if (different)
        (Icons.error_rounded, red)
      else
        waiting,
    ];

    return Padding(
      key: const ValueKey('transfer-timeline'),
      padding: const EdgeInsets.only(top: 18, bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final (i, step) in labels.indexed)
                Expanded(
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Divider(
                              color: i == 0 ? Colors.transparent : line,
                            ),
                          ),
                          Icon(steps[i].$1, color: steps[i].$2, size: 19),
                          Expanded(
                            child: Divider(
                              color: i == 3 ? Colors.transparent : line,
                            ),
                          ),
                        ],
                      ),
                      gap(5),
                      Text(
                        step,
                        textAlign: TextAlign.center,
                        style: txt(12, FontWeight.w700, steps[i].$2),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          if (stage.dispatched) ...[
            gap(14),
            if (result == null)
              Text(
                t(
                  'Checking the receiving invoice…',
                  'Орлогын падааныг шалгаж байна…',
                ),
                style: txt(13, FontWeight.w500, muted),
              )
            else ...[
              Text(
                switch (result.outcome) {
                  TransferOutcome.matched when result.checkedLots => t(
                    'Receipt verified · Lots, expiry dates and quantities match.',
                    'Орлого баталгаажлаа · Цуврал, дуусах хугацаа, тоо таарч байна.',
                  ),
                  TransferOutcome.matched => t(
                    'Receipt verified · All variant quantities match.',
                    'Орлого баталгаажлаа · Хувилбар бүрийн тоо таарч байна.',
                  ),
                  TransferOutcome.different when result.checkedLots => t(
                    'Lot, expiry or quantity mismatch. Compare the receipt lines. Do not dispatch again.',
                    'Цуврал, хугацаа эсвэл тоо зөрүүтэй. Орлогын мөрүүдийг харьцуулна уу. Дахин илгээж болохгүй.',
                  ),
                  TransferOutcome.different => t(
                    'Quantity mismatch · Check the receiving invoice.',
                    'Тоо зөрүүтэй · Орлогын падааныг шалгана уу.',
                  ),
                  TransferOutcome.inTransit => t(
                    'In transit · Waiting for the receiving branch to count the goods.',
                    'Замд яваа · Хүлээн авах салбар тоолж баталгаажуулахыг хүлээж байна.',
                  ),
                  TransferOutcome.notListed => t(
                    'No linked receipt in the current list. Refresh both branches and check the stock movement in POS. Do not dispatch again.',
                    'Холбогдсон орлого алга. Хоёр салбарыг шинэчилж, POS дээр зарлага гарсан эсэхийг шалгана уу. Дахин илгээж болохгүй.',
                  ),
                  TransferOutcome.unavailable => t(
                    'Unable to verify the receipt. Refresh invoices and check access to both branches.',
                    'Орлогыг шалгаж чадсангүй. Падаанаа шинэчилж, хоёр салбарт хандах эрхээ шалгана уу.',
                  ),
                },
                key: ValueKey('transfer-check-${result.outcome.name}'),
                style: txt(13, FontWeight.w700, steps.last.$2),
              ),
              if (server != null) ...[
                gap(5),
                for (final (what, who, at) in [
                  (t('Sent', 'Илгээсэн'), server.shippedBy, server.shippedAt),
                  if (!server.inTransit)
                    (
                      t('Received', 'Хүлээн авсан'),
                      {
                        server.receiver,
                        server.receivedBy,
                      }.where((s) => s.isNotEmpty).join(', '),
                      server.receivedAt,
                    ),
                ])
                  Text(
                    [
                      what,
                      if (who.isNotEmpty) who,
                      if (at != null) DateFormat('yyyy-MM-dd HH:mm').format(at),
                    ].join(' · '),
                    style: txt(12, FontWeight.w500, muted),
                  ),
              ],
              if (result.receipt != null ||
                  server != null && !server.inTransit) ...[
                gap(5),
                if (result.receipt != null)
                  SelectableText(
                    result.receipt!.number,
                    style: txt(12, FontWeight.w500, muted),
                  ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    key: const ValueKey('transfer-compare'),
                    onPressed: () => showComparison(context, result),
                    icon: const Icon(Icons.receipt_long_outlined, size: 18),
                    label: Text(
                      t(
                        'Compare receipt lines',
                        'Орлогын мөрүүдийг харьцуулах',
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ],
        ],
      ),
    );
  }

  void showComparison(BuildContext context, TransferComparison result) {
    final t = w.t;
    final lots = {
      for (final line in result.server?.lines ?? <ServerTransferLine>[])
        if (line.receivedLot.isNotEmpty) line.item: line.receivedLot,
    };
    bool same(TransferQuantity r) => r.matches && lots[r] == null;
    final rows = [
      ...result.rows.where((r) => !same(r)),
      ...result.rows.where(same),
    ];
    showDialog<void>(
      context: context,
      builder: (c) => Dialog(
        insetPadding: const EdgeInsets.all(14),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 520, maxWidth: 580),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      t(
                        'Sent → Originally received',
                        'Илгээсэн → Анх орлогод авсан',
                      ),
                      style: txt(17, FontWeight.w800),
                    ),
                    gap(5),
                    if (result.receipt != null)
                      SelectableText(
                        result.receipt!.number,
                        style: txt(12, FontWeight.w500, muted),
                      ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: rows.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (_, index) {
                    final row = rows[index];
                    final item = row.item;
                    final name = [
                      item.name,
                      item.variant,
                      item.ref,
                      if (result.checkedLots) ...[
                        if (item.warehouseId.isNotEmpty)
                          w.remote?.warehouseLabel(item.warehouseId) ??
                              item.warehouseId,
                        item.lot.isEmpty
                            ? t('Missing lot', 'Цувралгүй')
                            : 'LOT ${item.lot}',
                        item.expiry == null
                            ? t('No expiry', 'Хугацаагүй')
                            : date(item.expiry),
                        if (lots[row] != null)
                          t(
                            'arrived as LOT ${lots[row]}',
                            'LOT ${lots[row]} ирсэн',
                          ),
                      ],
                    ].where((v) => v.isNotEmpty).join(' · ');
                    return Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 12,
                      ),
                      child: Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        runSpacing: 5,
                        spacing: 12,
                        children: [
                          Text(
                            name.isEmpty ? item.variantId : name,
                            style: txt(14, FontWeight.w600),
                          ),
                          Text(
                            '${_invoiceMagnitude(row.sent)} → ${_invoiceMagnitude(row.received)}',
                            style: txt(
                              14,
                              FontWeight.w700,
                              same(row) ? teal : red,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () => Navigator.pop(c),
                  child: Text(t('Close', 'Хаах')),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
