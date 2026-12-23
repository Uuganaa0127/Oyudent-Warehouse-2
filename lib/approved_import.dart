part of 'main.dart';

class _AiEntry extends StatefulWidget {
  const _AiEntry(this.w);
  final Workspace w;
  @override
  State<_AiEntry> createState() => _AiEntryState();
}

class _AiEntryState extends State<_AiEntry> {
  bool busy = false;
  Workspace get w => widget.w;
  Future<void> review() async {
    final row = await chooseApproval(context, mn: w.mn);
    if (row == null || !mounted) return;
    final images = row['images'] as Map<String, String>;
    final ready = <String, String>{};
    var warning = row['photoWarning'] == true;
    for (final entry in images.entries) {
      try {
        ready[entry.key] = await preparePhoto(base64Decode(entry.value));
      } catch (_) {
        warning = true;
      }
    }
    if (!mounted) return;
    if (warning) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            w.t(
              'Some photos could not be read. Check each variant.',
              'Зарим зургийг уншиж чадсангүй. Хувилбар бүрийг шалгана уу.',
            ),
          ),
        ),
      );
    }
    final inputs = <VariantInput>[];
    for (final v in row['variants']) {
      final photo = ready[v['photoFile']] ?? ready[row['cover']];
      inputs.add(
        VariantInput(
          ref: inputs.isEmpty ? row['ref'] : '',
          size: v['sizeCode'],
          weight: v['weight'],
          color: v['colorCode'],
          unit: v['unitCode'],
          barcode: v['barCode'],
          photos: [?photo],
        ),
      );
    }
    if (inputs.isEmpty) return;
    final saved = await showDialog<List<Variant>>(
      context: context,
      builder: (_) => _CatalogDialog(
        w,
        initialManufacturer: row['brand'],
        initialName: row['title'],
        initialMnName: row['mnName'],
        initialEn: row['en'],
        initialMn: row['mn'],
        initialVariant: inputs.first,
        additionalVariants: inputs.skip(1).toList(),
        draftSource: 'warehouse-ai:${row["id"]}',
      ),
    );
    if (mounted && saved != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(w.t('Product registered.', 'Бараа бүртгэлээ.'))),
      );
    }
  }

  Future<void> run(Future<void> Function() action) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerLeft,
    child: OutlinedButton.icon(
      onPressed: busy ? null : () => run(review),
      icon: const Icon(Icons.playlist_add_check, size: 18),
      label: Text(w.t('Import approved products', 'Баталсан бараа оруулах')),
    ),
  );
}
