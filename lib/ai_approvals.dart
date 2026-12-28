part of 'main.dart';

typedef _Record = Map<String, dynamic>;

/// Opens only approved products. Drafts are read from a user-chosen export,
/// never discovered by scanning disks or the other company's workspace.
Future<Map<String, dynamic>?> chooseApproval(
  BuildContext context,
  Workspace w,
) => showDialog<_Record>(context: context, builder: (_) => _Approvals(w));

class _Approvals extends StatefulWidget {
  const _Approvals(this.w);
  final Workspace w;
  @override
  State<_Approvals> createState() => _ApprovalsState();
}

class _ApprovalsState extends State<_Approvals> {
  final folder = TextEditingController();
  final input = TextEditingController();
  final scroll = ScrollController();
  String query = '', error = '';
  String? source;
  bool busy = true;
  List<_Record> rows = [];
  String t(String en, String mn) => widget.w.t(en, mn);

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    folder.dispose();
    input.dispose();
    scroll.dispose();
    super.dispose();
  }

  Future<void> load() async {
    final dir = folder.text.trim().replaceAll('"', '');
    setState(() {
      busy = true;
      error = '';
      rows = [];
    });
    try {
      if (dir.isNotEmpty && !RegExp(r'^[a-zA-Z]:[\\/]').hasMatch(dir)) {
        throw FormatException(
          t(
            'Enter a local Product-data folder.',
            'Product-data хавтасны замыг оруулна уу.',
          ),
        );
      }
      source = dir.isEmpty ? null : dir;
      final list = await warehouseAiApproved(directory: source);
      if (mounted) setState(() => rows = list);
    } on FormatException catch (e) {
      if (mounted) setState(() => error = e.message);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> select(_Record row) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final photos = (row['photos'] as List).cast<String>();
      final images = <String, String>{};
      final needed = <String>{
        if (photos.isNotEmpty) photos.first,
        for (final variant in row['variants'])
          if (variant['photoFile'] != '') variant['photoFile'],
      };
      int total = 0;
      for (final name in needed) {
        final url = await warehouseAiPhoto(name, directory: source);
        if (url == null) continue;
        total += url.length;
        if (total > 42000000) break;
        images[name] = url.split(',').last;
      }
      if (!mounted) return;
      Navigator.pop(context, <String, dynamic>{
        ...row,
        if (photos.isNotEmpty) 'cover': photos.first,
        'images': images,
        'photoWarning': images.length != needed.length,
        if (row['supplierCode'] == '') 'supplierCode': null,
        if (row['categoryCode'] == '') 'categoryCode': null,
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          busy = false;
          error = t('Could not read this product.', 'Барааг уншиж чадсангүй.');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final matches = rows
        .where(
          (r) => [
            r['title'],
            r['mnName'],
            r['brand'],
            r['ref'],
            r['barcode'],
            for (final variant in (r['variants'] as List).whereType<Map>()) ...[
              variant['ref'],
              variant['barcode'],
            ],
          ].join(' ').toLowerCase().contains(query),
        )
        .toList();
    return AlertDialog(
      title: Text(
        t('Import earlier approvals', 'Warehouse AI-д баталсан бараа'),
      ),
      insetPadding: const EdgeInsets.all(12),
      content: SizedBox(
        width: 570,
        height: 440,
        child: Column(
          children: [
            TextField(
              controller: folder,
              enabled: !busy,
              onSubmitted: (_) => load(),
              decoration: InputDecoration(
                labelText: t(
                  'Product-data folder (optional)',
                  'Product-data хавтас (заавал биш)',
                ),
                hintText: t('Leave blank for this app', 'Энэ программын сан'),
                suffixIcon: IconButton(
                  onPressed: busy ? null : load,
                  icon: const Icon(Icons.refresh),
                  tooltip: t('Load folder', 'Унших'),
                ),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: input,
              onChanged: (v) => setState(() => query = v.trim().toLowerCase()),
              decoration: InputDecoration(
                prefixIcon: ProductScanButton(
                  w: widget.w,
                  enabled: !busy,
                  key: const ValueKey('approvals-scan'),
                  onCode: (code) {
                    input.text = code;
                    setState(() => query = code.toLowerCase());
                  },
                ),
                hintText: t('Product, brand or REF', 'Бараа, брэнд, REF'),
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: busy
                  ? const Center(child: CircularProgressIndicator())
                  : matches.isEmpty
                  ? SingleChildScrollView(
                      child: Text(
                        error.isNotEmpty
                            ? error
                            : rows.isEmpty
                            ? t(
                                'Choose an existing Product-data folder that contains Approved.json. Review each product before registering it.',
                                'Approved.json файлтай Product-data хавтсыг сонгоно уу. Бараа бүрийг бүртгэхээс өмнө шалгана уу.',
                              )
                            : t('No matches', 'Илэрц алга'),
                      ),
                    )
                  : WarehousePages(
                      w: widget.w,
                      id: 'approvals',
                      rows: matches,
                      resetKey: query,
                      bounded: true,
                      scrollController: scroll,
                      builder: (page) => ListView.builder(
                        controller: scroll,
                        itemCount: page.length,
                        itemBuilder: (_, i) {
                          final r = page[i];
                          return ListTile(
                            title: Text(
                              r['title'],
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              [
                                r['brand'],
                                r['ref'],
                                '${r["variants"].length} ${t('variants', 'хувилбар')}',
                              ].where((v) => v != '').join(' · '),
                            ),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () => select(r),
                          );
                        },
                      ),
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(t('Cancel', 'Цуцлах')),
        ),
      ],
    );
  }
}
