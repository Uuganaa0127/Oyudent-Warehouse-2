part of 'main.dart';

bool _canShipOrder(Map<String, dynamic> access) {
  final roles = access['roles'], permissions = access['perms'];
  // Older profiles omit the permission list. The API authorizes every POST.
  return access['roleCode'] == 'SUPER_ADMIN' ||
      (roles is List && roles.contains('SUPER_ADMIN')) ||
      permissions is! List ||
      permissions.contains('POST_API_V1_ORDER_ID_SHIP');
}

Future<bool> _confirmDispatch(
  BuildContext context,
  Workspace w,
  TransferDispatch review,
) async {
  final t = w.t, invoice = review.invoice;
  final receiver = w.branchChoices.singleWhere((b) => b.id == review.receiver);
  final route = t(
    'From ${w.selectedBranch!.label} to ${receiver.label}',
    '${w.selectedBranch!.label} салбараас ${receiver.label} салбар руу',
  );
  return await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          insetPadding: const EdgeInsets.all(14),
          title: Text(t('Dispatch this transfer?', 'Зарлага гаргах уу?')),
          content: SizedBox(
            width: 490,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(route, style: txt(16, FontWeight.w800, ink)),
                gap(4),
                Text(
                  '${invoice.number}  ·  ${invoice.lines.length} ${t(invoice.lines.length == 1 ? "line" : "lines", "мөр")}',
                  style: txt(13, FontWeight.w600, muted),
                ),
                gap(12),
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: invoice.lines.length,
                    separatorBuilder: (_, _) => const Divider(),
                    itemBuilder: (_, i) {
                      final row = invoice.lines[i];
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 7),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    row.name.isEmpty ? row.productId : row.name,
                                    style: txt(14, FontWeight.w700, ink),
                                  ),
                                  Text(
                                    [
                                      row.ref,
                                      row.variant,
                                      review.warehouses[i],
                                      if (row.lot.isNotEmpty) 'LOT ${row.lot}',
                                      if (row.expiry != null)
                                        '${t("Expiry", "Дуусах")} ${date(row.expiry)}',
                                    ].where((s) => s.isNotEmpty).join(' · '),
                                    style: txt(12, FontWeight.w500, muted),
                                  ),
                                ],
                              ),
                            ),
                            gap(8),
                            Text(
                              '× ${_invoiceMagnitude(row.originalQuantity!)}',
                              style: txt(15, FontWeight.w800, indigo),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
                gap(12),
                Text(
                  review.exactLots
                      ? t(
                          'Only the selected lots will be issued. The receiving invoice keeps their lot numbers and expiry dates.',
                          'Сонгосон цувралаас зарлага гаргана. Орлогын падаанд цувралын дугаар, дуусах хугацаа хэвээр хадгалагдана.',
                        )
                      : t(
                          'Dispatch uses the current server time. Stock is issued oldest first (FIFO) and a TR- receipt is created at the destination.',
                          'Серверийн одоогийн цагаар зарлага гаргана. Эхэлж орсон барааг түрүүлж хасаж (FIFO), хүлээн авах салбарт TR- орлого үүсгэнэ.',
                        ),
                  style: txt(13, FontWeight.w600, ink),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              key: const ValueKey('transfer-dispatch-cancel'),
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(t('Cancel', 'Болих')),
            ),
            FilledButton.icon(
              key: const ValueKey('transfer-dispatch-confirm'),
              onPressed: () => Navigator.pop(ctx, true),
              icon: const Icon(Icons.local_shipping_outlined, size: 18),
              label: Text(t('Dispatch now', 'Зарлага гаргах')),
            ),
          ],
        ),
      ) ??
      false;
}

void _showPosDispatch(
  BuildContext context,
  Workspace w,
  WarehouseInvoice invoice,
) {
  final t = w.t;
  showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      scrollable: true,
      title: Text(t('Dispatch from POS', 'POS-оос зарлага гаргах')),
      content: SizedBox(
        width: 430,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SelectableText(
              invoice.number,
              style: txt(16, FontWeight.w800, indigo),
            ),
            gap(14),
            Text(
              t(
                'In the sending branch, open Зарлага > Бүх зарлага. Refresh and find the invoice above.',
                'Илгээх салбарыг сонгож Зарлага > Бүх зарлага хэсгийг шинэчлээд дээрх падааныг олоорой.',
              ),
            ),
            if (invoice.status == 'PENDING') ...[
              gap(12),
              const Text('Бэлтгэж эхлэх > Бэлтгэж байна төлөвт шилжүүлэх'),
            ],
            gap(12),
            Text(
              t(
                'Зарлагын баримт үүсгэх > select date > Хүргэлт бүртгэх',
                'Зарлагын баримт үүсгэх > огноо сонгох > Хүргэлт бүртгэх',
              ),
            ),
            gap(12),
            Text(
              t(
                '“Баримт үүсгэхгүй” only changes the status. After dispatch, refresh Transfers and check the TR- receipt.',
                '“Баримт үүсгэхгүй” нь зөвхөн төлөв өөрчилнө. Зарлага гаргасны дараа Шилжүүлэг хэсгийг шинэчилж TR- орлогыг шалгаарай.',
              ),
              style: txt(13, FontWeight.w600, amber),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: Text(t('Close', 'Хаах')),
        ),
      ],
    ),
  );
}
