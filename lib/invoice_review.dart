part of 'main.dart';

extension _ImportProducts on _HomeState {
  Future<void> addWithAI() async {
    if (scaffold.currentState?.isDrawerOpen ?? false) {
      scaffold.currentState!.closeDrawer();
    }
    if (w.connected && w.remote == null) {
      tell(
        t(
          'Choose a branch before registering products.',
          'Бараа бүртгэхийн өмнө салбар сонгоно уу.',
        ),
      );
      return;
    }
    final ref = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _BrandAssistant(w),
    );
    if (!mounted || ref == null) return;
    go(_Page.products);
    search.text = ref;
    searchFor(ref);
    tell(t('Product registered · $ref', 'Бараа бүртгэлээ · $ref'));
  }
}

class _ReaderControls extends StatelessWidget {
  const _ReaderControls(this.w, {this.changed, this.disabled = false});
  final Workspace w;
  final VoidCallback? changed;
  final bool disabled;
  @override
  Widget build(BuildContext context) {
    final t = w.t;
    void apply() {
      w.commit();
      changed?.call();
    }

    return ListenableBuilder(
      listenable: w,
      builder: (context, _) => Panel(
        pad: 14,
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                tileIcon(Icons.auto_awesome_rounded, indigo),
                gap(12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      label(
                        t('Local AI', 'Дотоод AI'),
                        weight: FontWeight.w700,
                      ),
                      gap(3),
                      label(
                        !windowsReader
                            ? t(
                                'GPU features are off on this device. Paste invoice text or enter products manually.',
                                'Энэ төхөөрөмж дээр GPU унтраалттай. Бичвэр хуулж оруулах эсвэл гараар бүртгэнэ үү.',
                              )
                            : w.checking
                            ? t('Checking NVIDIA GPU…', 'GPU шалгаж байна…')
                            : !w.readerAvailable
                            ? t(
                                'Set up local AI to use CPU or check your NVIDIA GPU again.',
                                'Дотоод AI суулгаж CPU ашиглах эсвэл NVIDIA GPU-г дахин шалгана уу.',
                              )
                            : w.readerActive
                            ? t(
                                'Read invoice photos and PDFs on this PC.',
                                'Энэ компьютер дээр зураг болон PDF уншина.',
                              )
                            : t(
                                'AI is off. Use Windows OCR or paste invoice text.',
                                'AI унтраалттай. Windows OCR ашиглах эсвэл бичвэр оруулна уу.',
                              ),
                        size: 12,
                        color: muted,
                        lines: 4,
                      ),
                    ],
                  ),
                ),
                gap(8),
                Switch(
                  key: const ValueKey('ai-switch'),
                  value: w.readerActive,
                  onChanged: disabled || w.checking || !w.readerAvailable
                      ? null
                      : (v) {
                          w.localAI = v;
                          if (!v) w.learning.stop();
                          apply();
                        },
                ),
              ],
            ),
            if (canDownloadWeights)
              _AiSetupPanel(w, disabled: disabled, changed: changed),
            if (windowsReader && !w.readerAvailable && !w.checking)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  icon: const Icon(Icons.refresh_rounded, size: 16),
                  onPressed: disabled
                      ? null
                      : () async {
                          await w.refreshHardware();
                          if (context.mounted) changed?.call();
                        },
                  label: Text(t('Check again', 'Дахин шалгах')),
                ),
              ),
            if (w.readerActive) ...[
              gap(12),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final option in [
                    ('auto', t('Auto', 'Автомат')),
                    ('qwen', 'Qwen3-VL 4B'),
                    ('gemma', 'Gemma 4 E2B'),
                  ])
                    ChoiceChip(
                      key: ValueKey('reader-${option.$1}'),
                      label: Text(option.$2),
                      selected: w.readerModel == option.$1,
                      onSelected: disabled
                          ? null
                          : (selected) {
                              if (selected) {
                                w.readerModel = option.$1;
                                apply();
                              }
                            },
                    ),
                ],
              ),
              _LearningSettings(w, apply, disabled),
            ],
          ],
        ),
      ),
    );
  }
}

class _LearningSettings extends StatelessWidget {
  const _LearningSettings(this.w, this.apply, this.disabled);
  final Workspace w;
  final VoidCallback apply;
  final bool disabled;
  @override
  Widget build(BuildContext context) {
    final l = w.learning, t = w.t;
    final model = l.active;
    final supported = w.hardware.trainer || w.engine != null;
    final records = supported ? l.examples.entries : l.remembered;
    final count = records.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Divider(height: 20, color: line),
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  label(
                    supported
                        ? t('Invoice matching', 'Падааны тулгалт')
                        : t(
                            'Remember reviewed matches',
                            'Шалгасан тулгалтыг санах',
                          ),
                    weight: FontWeight.w700,
                  ),
                  gap(3),
                  Text(
                    t(
                      'Learn from reviewed invoice lines on this PC. Suggestions require confirmation.',
                      'Энэ компьютер дээр шалгасан падааны мөрөөс сурна. Саналыг заавал батална.',
                    ),
                    style: txt(12, FontWeight.w400, muted),
                  ),
                ],
              ),
            ),
            gap(10),
            Switch(
              key: const ValueKey('gpu-learning'),
              value: w.matchingActive,
              onChanged: disabled
                  ? null
                  : (v) {
                      if (v) {
                        l.enabled = true;
                      } else {
                        l.stop();
                      }
                      apply();
                    },
            ),
          ],
        ),
        if (w.matchingActive) ...[
          gap(6),
          _SupplierPerformance(w),
          if (l.busy) ...[const LinearProgressIndicator(), gap(4)],
          if (count > 0 ||
              l.suppliers.summaries(_supplierScope(w)).isEmpty ||
              l.busy)
            Text(
              !supported
                  ? t(
                      '$count saved · Exact matches only',
                      '$count хадгалсан · Зөвхөн яг таарсан тулгалт',
                    )
                  : l.busy
                  ? t(
                      'Learning on this PC…',
                      'Энэ компьютер дээр сургаж байна…',
                    )
                  : l.failed
                  ? t(
                      'Training failed. Previous matches are unchanged.',
                      'Сургалт амжилтгүй. Өмнөх загварыг хэвээр үлдээлээ.',
                    )
                  : t(
                      '$count reviewed examples · ${model == null ? "No trained model yet" : "${model['rows'].length} trained"}',
                      '$count шалгасан мөр · ${model == null ? "Загваргүй" : "${model['rows'].length} мөрөөр сургасан"}',
                    ),
              style: txt(12, FontWeight.w500, l.failed ? red : indigo),
            ),
          if (supported && model != null && model['tested'] > 0)
            Text(
              t(
                "Held-out examples   AI ${model['correct']}/${model['tested']}  ·  Text similarity ${model['baseline']}/${model['tested']}",
                "Шалгах өгөгдөл   AI ${model['correct']}/${model['tested']}  ·  Бичвэр ${model['baseline']}/${model['tested']}",
              ),
              style: txt(12, FontWeight.w500, muted),
            ),
          if (count > 0)
            Wrap(
              spacing: 8,
              runSpacing: 2,
              children: [
                if (supported)
                  TextButton.icon(
                    icon: const Icon(Icons.model_training_rounded, size: 17),
                    onPressed: l.busy || disabled
                        ? null
                        : () => w.trainMatcher(),
                    label: Text(t('Train now', 'Сургах')),
                  ),
                TextButton(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (c) => _Sheet(
                      title: t('Reviewed matches', 'Шалгасан тулгалт'),
                      child: WarehousePages(
                        w: w,
                        id: 'reviewed-matches',
                        rows: records.toList().reversed.toList(),
                        resetKey: w.branch,
                        builder: (page) => Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final pair in page) ...[
                              label(pair.key, lines: 3),
                              label(
                                w.book.variants
                                        .where((v) => v.id == pair.value)
                                        .firstOrNull
                                        ?.ref ??
                                    '—',
                                color: indigo,
                              ),
                              Divider(height: 20, color: line),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                  child: Text(t('History', 'Түүх')),
                ),
                if (supported && l.previous != null)
                  TextButton(
                    onPressed: l.busy || disabled
                        ? null
                        : () {
                            l.rollback();
                            apply();
                          },
                    child: Text(
                      t('Swap with previous model', 'Өмнөх загварт шилжих'),
                    ),
                  ),
              ],
            ),
        ],
      ],
    );
  }
}
