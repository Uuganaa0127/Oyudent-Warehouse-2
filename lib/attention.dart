part of 'main.dart';

bool _missingDetails(Item i) =>
    i.qty > 0 && (i.lot.trim().isEmpty || i.expiry == null);

extension _ActionQueue on _HomeState {
  Widget _attention(
    _DashboardStock? stock,
    List<WarehouseInvoice> receipts,
    List<WarehouseInvoice> transfers,
    int incoming,
    double spacing,
  ) {
    final waiting = transfers
        .where((doc) => _TransferStage.of(doc)?.awaitingDispatch == true)
        .toList();
    final dispatch = waiting.length;
    final openings = receipts.where((doc) => doc.isNegativeStock);
    final deficits = openings
        .where((doc) => doc.lines.any((line) => (line.stockBalance ?? 0) < 0))
        .toList();
    final negative = deficits.length;
    final unknown = openings
        .where(
          (doc) =>
              doc.partial ||
              doc.lines.isEmpty ||
              doc.lines.any((line) => line.stockBalance == null),
        )
        .length;
    final canReview =
        w.connected &&
        w.remote != null &&
        CountAccess.fromUser(w.session!.access) == CountAccess.decide;
    final alerts = <Widget>[];
    void add(
      String key,
      String text,
      IconData icon,
      Color tint,
      VoidCallback open,
    ) {
      alerts.add(
        Material(
          color: tint.withValues(alpha: .095),
          borderRadius: radius(9),
          child: InkWell(
            key: ValueKey('attention-$key'),
            onTap: open,
            borderRadius: radius(9),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 10, 8, 10),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, color: tint, size: 17),
                  gap(7),
                  Flexible(
                    child: label(
                      text,
                      size: 13,
                      color: tint,
                      weight: FontWeight.w700,
                      lines: 2,
                    ),
                  ),
                  gap(6),
                  Icon(Icons.chevron_right_rounded, color: tint, size: 16),
                ],
              ),
            ),
          ),
        ),
      );
    }

    if (canReview) {
      for (final id in w.syncChecks) {
        add(
          'sync-$id',
          t('Check sync · #$id', 'Хадгалалт шалгах · #$id'),
          Icons.sync_problem_rounded,
          red,
          () => showDialog<void>(
            context: context,
            builder: (_) => _ServerCountHistory(w, review: true, initialId: id),
          ),
        );
      }
    }
    if (negative > 0 || unknown > 0) {
      add(
        'negative',
        negative > 0
            ? t('Negative stock · $negative', 'Сөрөг үлдэгдэл · $negative')
            : t(
                'Check POS balances · $unknown',
                'POS үлдэгдэл шалгах · $unknown',
              ),
        Icons.remove_circle_outline,
        negative > 0 ? red : amber,
        () {
          if (negative == 1 && unknown == 0) {
            _InvoiceDisplay(context, w).show(deficits.single);
            return;
          }
          go(_Page.receipts);
          update(() => negativeOnly = true);
        },
      );
    }
    if (dispatch > 0) {
      add(
        'dispatch',
        t('Pending dispatch · $dispatch', 'Илгээхийг хүлээж буй · $dispatch'),
        Icons.local_shipping_outlined,
        amber,
        () {
          if (dispatch == 1) {
            _InvoiceDisplay(context, w).show(waiting.single);
            return;
          }
          go(_Page.transfers);
          update(() => dispatchOnly = true);
        },
      );
    }
    if (stock != null) {
      final soonCount = stock.expiry.count;
      if (soonCount > 0) {
        add(
          'expiry',
          t('Review expiry · $soonCount', 'Хугацаа шалгах · $soonCount'),
          Icons.event_outlined,
          stock.expired > 0 ? red : amber,
          () => go(_Page.inventory, _Filter.expiry),
        );
      }
      final missing = stock.incomplete;
      if (missing > 0) {
        add(
          'missing',
          t(
            'Missing lot or expiry · $missing',
            'Цуврал эсвэл хугацаа дутуу · $missing',
          ),
          Icons.edit_note_rounded,
          amber,
          () => go(_Page.inventory, _Filter.incomplete),
        );
      }
    }
    if (incoming > 0) {
      add(
        'incoming',
        t('Receive invoices · $incoming', 'Падаан хүлээн авах · $incoming'),
        Icons.move_to_inbox_outlined,
        indigo,
        () {
          final invoice = w.incomingPending.singleOrNull;
          if (invoice == null) {
            go(_Page.incoming);
          } else {
            _openArrival(context, w, invoice);
          }
        },
      );
    }
    if (alerts.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsets.only(top: spacing),
      child: Panel(
        pad: 14,
        Wrap(
          spacing: 9,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: label(
                t('Needs attention', 'Анхаарах зүйлс'),
                weight: FontWeight.w800,
                size: 15,
              ),
            ),
            ...alerts,
          ],
        ),
      ),
    );
  }
}
