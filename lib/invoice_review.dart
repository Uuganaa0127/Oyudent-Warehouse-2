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
                            : !w.hardware.reader
                            ? t(
                                'GPU off · Requires RTX 3060 or better with 5.2 GB free. Windows OCR is available separately.',
                                'GPU унтраалттай · RTX 3060 ба 5.2 ГБ сул санах ой шаардлагатай. Windows OCR ашиглаж болно.',
                              )
                            : w.readerActive
                            ? t(
                                'Invoice photos and PDFs · RTX 3060 or better',
                                'Зураг, PDF унших · RTX 3060 ба түүнээс дээш',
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
                  onChanged: disabled || w.checking || !w.hardware.reader
                      ? null
                      : (v) {
                          w.localAI = v;
                          if (!v) w.learning.stop();
                          apply();
                        },
                ),
              ],
            ),
            if (windowsReader && !w.hardware.reader && !w.checking)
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
              if (w.readerModel == 'qwen' && canDownloadWeights)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    key: const ValueKey('qwen-setup'),
                    onPressed: disabled
                        ? null
                        : () async {
                            final ready = await showDialog<bool>(
                              context: context,
                              barrierDismissible: false,
                              builder: (c) => _WeightSetup(w),
                            );
                            if (context.mounted && ready == true) {
                              changed?.call();
                            }
                          },
                    icon: const Icon(Icons.download_outlined, size: 18),
                    label: Text(t('Set up Qwen3-VL 4B', 'Qwen3-VL 4B суулгах')),
                  ),
                ),
              _LearningSettings(w, apply, disabled),
            ],
          ],
        ),
      ),
    );
  }
}

class _WeightSetup extends StatefulWidget {
  const _WeightSetup(this.w);
  final Workspace w;
  @override
  State<_WeightSetup> createState() => _WeightSetupState();
}

class _WeightSetupState extends State<_WeightSetup> {
  QwenDownload? task;
  String stateText = '';
  bool done = false;
  String t(String en, String mn) => widget.w.t(en, mn);
  @override
  void dispose() {
    task?.cancel();
    super.dispose();
  }

  Future<void> run() async {
    final download = QwenDownload();
    setState(() {
      task = download;
      stateText = t('Checking installed files…', 'Файлуудыг шалгаж байна…');
    });
    try {
      await download.run((name, step, bytes) {
        if (!mounted || download.cancelled) return;
        setState(
          () => stateText =
              '${step == 1 ? 'Qwen3-VL 4B' : 'mmproj'}  ·  $step / 2  ·  ${bytes ~/ 1000000} MB',
        );
      });
      if (!mounted || download.cancelled) return;
      done = true;
      stateText = t(
        'Both model files verified. Open Receipts to check the invoice reader.',
        'Хоёр файлыг шалгалаа. Орлого цэсэнд GPU болон програмын бэлэн байдлыг шалгана уу.',
      );
    } catch (e) {
      stateText = download.cancelled
          ? ''
          : e is FormatException && e.message == 'existing'
          ? t(
              'A different file with the same name already exists. Move it to a backup folder before retrying.',
              'Ижил нэртэй өөр файл байна. Нөөц хавтас руу шилжүүлээд дахин оролдоно уу.',
            )
          : t(
              'Download or verification failed. Check internet access and free disk space. You can still use Gemma or OCR.',
              'Татаж шалгаж чадсангүй. Интернэт болон сул зайг шалгана уу. Gemma эсвэл OCR ашиглаж болно.',
            );
    } finally {
      if (mounted) setState(() => task = null);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: task == null,
    child: AlertDialog(
      title: const Text('Qwen3-VL 4B'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                t(
                  'Download two files from Qwen on Hugging Face (about 3 GB). The app verifies them before use. Invoice files and the catalog stay on this PC.',
                  'Hugging Face дахь Qwen-ээс 2 файл (3 ГБ орчим) татаж шалгана. Падаан болон барааны бүртгэл зөвхөн энэ компьютер дээр үлдэнэ.',
                ),
              ),
              gap(10),
              const SelectableText(
                r'%USERPROFILE%\Oyudent-AI\Models\Qwen3-VL-4B',
              ),
              if (task != null) ...[gap(16), const LinearProgressIndicator()],
              if (stateText.isNotEmpty) ...[
                gap(10),
                Text(
                  stateText,
                  style: txt(
                    13,
                    FontWeight.w500,
                    done
                        ? teal
                        : task == null
                        ? red
                        : indigo,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            if (task != null) {
              task!.cancel();
            } else {
              Navigator.pop(context, done);
            }
          },
          child: Text(done ? t('Done', 'Дуусгах') : t('Cancel', 'Болих')),
        ),
        if (!done && task == null)
          FilledButton(
            onPressed: run,
            child: Text(t('Download and verify', 'Татаж шалгах')),
          ),
      ],
    ),
  );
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
    final count = l.examples.length;
    final supported = w.hardware.trainer;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(height: 20, color: line),
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  label(
                    t('GPU learning', 'GPU сургалт'),
                    weight: FontWeight.w700,
                  ),
                  gap(3),
                  Text(
                    !supported
                        ? t(
                            'CUDA PyTorch is unavailable on this device.',
                            'Энэ төхөөрөмж дээр CUDA PyTorch байхгүй.',
                          )
                        : t(
                            'Learn variant matches from reviewed invoice lines on this PC. Suggestions require confirmation.',
                            'Энэ компьютер дээр шалгасан падааны мөрөөс хувилбар тааруулж сурна. Саналыг заавал батална.',
                          ),
                    style: txt(12, FontWeight.w400, muted),
                  ),
                ],
              ),
            ),
            gap(10),
            Switch(
              key: const ValueKey('gpu-learning'),
              value: w.trainingActive,
              onChanged: disabled || !supported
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
        if (w.trainingActive) ...[
          gap(6),
          if (l.busy) ...[const LinearProgressIndicator(), gap(4)],
          Text(
            l.busy
                ? t(
                    'Training on ${w.hardware.gpu}…',
                    '${w.hardware.gpu} дээр сургаж байна…',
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
          if (model != null && model['tested'] > 0)
            Text(
              t(
                "Held-out examples   GPU ${model['correct']}/${model['tested']}  ·  Text similarity ${model['baseline']}/${model['tested']}",
                "Шалгах өгөгдөл   GPU ${model['correct']}/${model['tested']}  ·  Бичвэр ${model['baseline']}/${model['tested']}",
              ),
              style: txt(12, FontWeight.w500, muted),
            ),
          if (count > 0)
            Wrap(
              spacing: 8,
              runSpacing: 2,
              children: [
                TextButton.icon(
                  icon: const Icon(Icons.model_training_rounded, size: 17),
                  onPressed: l.busy || disabled ? null : () => w.trainMatcher(),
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
                        rows: l.examples.entries.toList().reversed.toList(),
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
                              const Divider(height: 20, color: line),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                  child: Text(t('History', 'Түүх')),
                ),
                if (l.previous != null)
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
