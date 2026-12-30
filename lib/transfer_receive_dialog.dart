part of 'main.dart';

bool _canReceiveTransfer(Map<String, dynamic> access) {
  final roles = access['roles'], permissions = access['perms'];
  // Older profiles omit the permission list. The API authorizes every POST.
  return access['roleCode'] == 'SUPER_ADMIN' ||
      (roles is List && roles.contains('SUPER_ADMIN')) ||
      permissions is! List ||
      permissions.contains('POST_API_V1_ORDER_ID_RECEIVE');
}

typedef _TransferCount = ({String receiver, List<WarehouseApiRow> lines});

/// Counts one transfer. Closes with null unless every line has a quantity.
class _TransferReceiveDialog extends StatefulWidget {
  const _TransferReceiveDialog(this.w, this.number, this.transfer);
  final Workspace w;
  final String number;
  final ServerTransfer transfer;
  @override
  State<_TransferReceiveDialog> createState() => _TransferReceiveDialogState();
}

class _TransferReceiveDialogState extends State<_TransferReceiveDialog> {
  final form = GlobalKey<FormState>();
  late final receiver = TextEditingController(
    text: widget.w.session?.displayName ?? '',
  );
  late final counts = [
    for (final _ in widget.transfer.lines) TextEditingController(),
  ];
  late final lots = [
    for (final _ in widget.transfer.lines) TextEditingController(),
  ];
  String t(String en, String mn) => widget.w.t(en, mn);
  num? count(int i) {
    final value = num.tryParse(counts[i].text.trim());
    return value == null || !value.isFinite || value < 0 ? null : value;
  }

  num get missing {
    num sum = 0;
    for (final (i, line) in widget.transfer.lines.indexed) {
      final n = count(i);
      if (n != null) sum += line.item.sent - n;
    }
    return sum;
  }

  bool get nothing =>
      [for (var i = 0; i < counts.length; i++) count(i)].every((n) => n == 0);

  @override
  void dispose() {
    for (final field in [receiver, ...counts, ...lots]) {
      field.dispose();
    }
    super.dispose();
  }

  void save() {
    if (!form.currentState!.validate() || nothing) return;
    final _TransferCount result = (
      receiver: receiver.text.trim(),
      lines: [
        for (final (i, line) in widget.transfer.lines.indexed)
          {
            'id': line.id,
            'quantity': counts[i].text.trim(),
            'batchNumber': lots[i].text.trim(),
          },
      ],
    );
    Navigator.pop(context, result);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    insetPadding: const EdgeInsets.all(14),
    title: Text(t('Receive transfer', 'Шилжүүлэг хүлээн авах')),
    content: SizedBox(
      width: 520,
      child: SingleChildScrollView(
        child: Form(
          key: form,
          onChanged: () => setState(() {}),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(widget.number, style: txt(13, FontWeight.w600, muted)),
              gap(6),
              Text(
                t(
                  'Enter what arrived. Enter 0 for missing products. These units are added to stock and cannot be edited later.',
                  'Бодитоор ирсэн тоог оруулна уу. Ирээгүй бараанд 0 гэж бичнэ. Энэ тоо үлдэгдэлд орох бөгөөд дараа нь засах боломжгүй.',
                ),
                style: txt(13, FontWeight.w500, ink),
              ),
              gap(10),
              TextFormField(
                key: const ValueKey('transfer-receiver'),
                controller: receiver,
                maxLength: 90,
                decoration: InputDecoration(
                  labelText: t('Received by', 'Хүлээн авсан ажилтан'),
                ),
                validator: (v) => v == null || v.trim().isEmpty
                    ? t('Enter a name.', 'Нэрээ оруулна уу.')
                    : null,
              ),
              for (final (i, line) in widget.transfer.lines.indexed) ...[
                gap(8),
                Text(
                  [
                    line.item.item.name,
                    line.item.item.ref,
                    line.item.item.lot.isEmpty
                        ? t('Missing lot', 'Цувралгүй')
                        : 'LOT ${line.item.item.lot}',
                    if (line.item.item.expiry != null)
                      date(line.item.item.expiry),
                    '${t("Sent", "Илгээсэн")} ${_invoiceMagnitude(line.item.sent)}',
                  ].where((s) => s.isNotEmpty).join(' · '),
                  style: txt(14, FontWeight.w700, ink),
                ),
                gap(6),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: TextFormField(
                        key: ValueKey('transfer-count-$i'),
                        controller: counts[i],
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: InputDecoration(
                          labelText: t('Received', 'Авсан тоо'),
                        ),
                        validator: (_) {
                          final n = count(i);
                          if (n == null) {
                            return t('Enter a quantity.', 'Тоо оруулна уу.');
                          }
                          return n > line.item.sent
                              ? t('More than sent.', 'Илгээснээс их.')
                              : null;
                        },
                      ),
                    ),
                    gap(8),
                    Expanded(
                      child: TextFormField(
                        key: ValueKey('transfer-lot-$i'),
                        controller: lots[i],
                        decoration: InputDecoration(
                          labelText: t('Different lot', 'Өөр лот ирсэн бол'),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
              if (nothing || missing > 0) ...[
                gap(10),
                Text(
                  nothing
                      ? t(
                          'Nothing arrived, so the transfer stays in transit.',
                          'Нэг ч бараа ирээгүй бол хүлээн авахгүй. Замд яваа хэвээр үлдэнэ.',
                        )
                      : t(
                          '${_invoiceMagnitude(missing)} short. The difference will be recorded.',
                          '${_invoiceMagnitude(missing)} дутуу. Зөрүү гэж бүртгэнэ.',
                        ),
                  key: const ValueKey('transfer-short'),
                  style: txt(13, FontWeight.w700, red),
                ),
              ],
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(t('Cancel', 'Болих')),
      ),
      FilledButton(
        key: const ValueKey('transfer-receive-confirm'),
        onPressed: nothing ? null : save,
        child: Text(t('Receive', 'Хүлээн авах')),
      ),
    ],
  );
}
