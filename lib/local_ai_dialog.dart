part of 'main.dart';

String _gib(int mib) => '${(mib / 1024).toStringAsFixed(1)} GiB';

String _components(LocalAiStatus info, Workspace w) => [
  if (info.model)
    w.t('${info.modelName} installed', '${info.modelName} суулгасан')
  else
    w.t(
      'One model for both tools · Qwen3-VL 4B + vision adapter (Hugging Face)',
      'Хоёр хэрэгсэлд нэг загвар · Qwen3-VL 4B + зураг таних модуль (Hugging Face)',
    ),
  if (info.needsRuntime)
    'llama.cpp + CUDA ${info.useCuda13 ? 13 : 12} (GitHub)',
].join(' · ');

// Prefer an available GPU, then an already tested Warehouse installation.
// Do not offer another installer when one setup can serve both tools.
LocalRuntime? _existingAi(Workspace w) =>
    w.deviceAI?.ready == true ? null : w.engine;

Future<void> showLocalAI(
  BuildContext context,
  Workspace w, {
  bool installNow = false,
}) async {
  final existing = _existingAi(w);
  if (existing != null) {
    await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _AiInstallDialog(w, existing: existing),
    );
  } else {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => LocalAiDialog(w, installNow: installNow),
    );
  }
}

/// A clean PC sees the download and size before consenting. The initial
/// hardware check can never start a download or load model weights.
class _LocalAIAction extends StatelessWidget {
  const _LocalAIAction(
    this.w, {
    this.login = false,
    this.disabled = false,
    this.changed,
  });
  final Workspace w;
  final bool login, disabled;
  final VoidCallback? changed;

  @override
  Widget build(BuildContext context) {
    final t = w.t;
    final info = w.deviceAI;
    final enabled = w.localAI || w.productAI;
    final existing = _existingAi(w);
    final download = existing == null && info != null && info.canInstall;
    final title = w.checking
        ? t('Checking local AI…', 'Дотоод AI шалгаж байна…')
        : download
        ? t(
            'Install and start AI · ${_gib(info.downloadMiB)}',
            'AI татаж эхлүүлэх · ${_gib(info.downloadMiB)}',
          )
        : enabled || (existing == null && info != null && !info.ready)
        ? t('Local AI settings', 'Дотоод AI тохиргоо')
        : t('Start AI', 'AI эхлүүлэх');
    final detail = w.checking
        ? ''
        : existing != null
        ? 'Qwen3-VL 4B · ${existing.cpu ? 'CPU' : 'NVIDIA CUDA'} · ${t('Installed', 'Суулгасан')}'
        : info == null
        ? ''
        : download
        ? _components(info, w)
        : info.ready
        ? '${info.modelName} · ${t("Invoices and translation", "Падаан ба орчуулга")}'
        : !info.eligible
        ? t(
            'Windows OCR and manual entry are available.',
            'Windows OCR болон гараар оруулах боломжтой.',
          )
        : t(
            'Check GPU memory, driver or disk space.',
            'GPU санах ой, драйвер, дискний зайг шалгана уу.',
          );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FilledButton.icon(
          key: ValueKey(login ? 'login-start-ai' : 'qwen-setup'),
          style: FilledButton.styleFrom(
            backgroundColor: soft,
            foregroundColor: indigo,
            side: BorderSide(color: line),
          ),
          icon: Icon(
            download ? Icons.download_rounded : Icons.memory_rounded,
            size: 20,
          ),
          label: FittedBox(fit: BoxFit.scaleDown, child: Text(title)),
          onPressed: disabled || w.checking
              ? null
              : () async {
                  await showLocalAI(context, w, installNow: download);
                  if (context.mounted) changed?.call();
                },
        ),
        if (detail.isNotEmpty) ...[
          gap(6),
          Text(
            detail,
            style: txt(11.5, FontWeight.w500, muted),
            textAlign: TextAlign.center,
          ),
        ],
      ],
    );
  }
}

/// Device setup runs independently of authentication. Its worker never
/// receives an account, a token or a real invoice.
class LocalAiDialog extends StatefulWidget {
  const LocalAiDialog(this.w, {super.key, this.setup, this.installNow = false});
  final bool installNow;
  final Workspace w;
  final LocalAiSetup? setup;
  @override
  State<LocalAiDialog> createState() => _LocalAiDialogState();
}

class _LocalAiDialogState extends State<LocalAiDialog> {
  Workspace get w => widget.w;
  String t(String en, String mn) => w.t(en, mn);
  late final setup = widget.setup ?? w.aiSetup;
  late final LoginSession? owner;
  bool get active => mounted && !closed && identical(owner, w.session);
  LocalAiStatus? status;
  String progress = '', failure = '';
  bool installing = false, stopping = false;
  bool closed = false;
  bool get busy => progress.isNotEmpty;
  bool get enabled => w.localAI || w.productAI;

  @override
  void initState() {
    super.initState();
    owner = w.session;
    final direct = widget.installNow && w.deviceAI?.canInstall == true;
    if (direct) status = w.deviceAI;
    unawaited(check(install: direct, launch: direct || !enabled));
  }

  @override
  void dispose() {
    if (installing) setup.cancel();
    super.dispose();
  }

  String issue(String code) => switch (code) {
    'changed' => t(
      'The installed files or GPU changed. Check again to see the new download size.',
      'Суулгасан файл эсвэл GPU өөрчлөгдлөө. Татах хэмжээг дахин шалгана уу.',
    ),
    'existing' => t(
      'A file with this name has different contents. Back up the existing file and check again.',
      'Ижил нэртэй өөр файл байна. Файлаа нөөцлөөд дахин шалгана уу.',
    ),
    'busy' => t(
      'Another AI task is running. Try again shortly.',
      'Өөр AI ажиллаж байна. Түр хүлээгээд дахин оролдоно уу.',
    ),
    'disk' => t(
      'Free some disk space and check again.',
      'Дискний зайг суллаад дахин шалгана уу.',
    ),
    'runtime' => t(
      'Check your NVIDIA driver and CUDA installation.',
      'NVIDIA драйвер болон CUDA суулгалтаа шалгана уу.',
    ),
    'hardware' => t(
      'Close other GPU applications and check again.',
      'GPU ашигладаг бусад програмаа хаагаад дахин шалгана уу.',
    ),
    'start' => t(
      'The model could not start. Check the NVIDIA driver and free video memory.',
      'Загвар эхэлсэнгүй. NVIDIA драйвер болон видео санах ойн сул зайг шалгана уу.',
    ),
    'download' => t(
      'Download or verification failed. Check your connection and disk space.',
      'Файлыг татаж шалгаж чадсангүй. Интернэт болон дискний зайгаа шалгана уу.',
    ),
    'cancelled' => t('Installation cancelled.', 'Суулгалтыг зогсоолоо.'),
    _ => t(
      'Could not check this PC. Try again or continue signing in.',
      'Компьютерийг шалгаж чадсангүй. Дахин шалгах эсвэл нэвтрэх боломжтой.',
    ),
  };

  void onProgress(String stage, int bytes) {
    if (!active || stopping) return;
    final name = switch (stage) {
      'runtime' => 'llama.cpp',
      'cuda' => 'CUDA',
      'model' => 'Qwen3-VL 4B',
      'projector' => t('Vision adapter', 'Зураг таних модуль'),
      'extract' => t('Installing files…', 'Файлуудыг суулгаж байна…'),
      _ => t('Verifying files…', 'Файлуудыг шалгаж байна…'),
    };
    final files = [
      if (status?.needsRuntime == true) ...['runtime', 'cuda'],
      if (status?.model == false) ...['model', 'projector'],
    ];
    final index = files.indexOf(stage);
    final prefix = index < 0 ? '' : '${index + 1}/${files.length} · ';
    setState(() {
      progress = '$prefix$name';
      if (bytes > 0) progress += ' · ${bytes ~/ 1048576} MiB';
    });
  }

  Future<void> check({bool install = false, bool launch = false}) async {
    if (busy || !active) return;
    setState(() {
      progress = install
          ? t('Preparing installation…', 'Суулгахад бэлдэж байна…')
          : t(
              'Checking hardware and installed models…',
              'Техник хангамж, суулгасан загваруудыг шалгаж байна…',
            );
      failure = '';
      installing = install;
    });
    var step = install ? 'download' : 'probe';
    try {
      final checked = install
          ? await setup.install(onProgress, approved: status!)
          : await setup.probe();
      if (!active) return;
      status = checked;
      if (stopping) throw const FormatException('cancelled');
      w.updateDeviceAI(checked);
      if (!launch || !checked.ready) return;
      step = 'start';
      setState(() {
        installing = false;
        progress = t(
          'Testing ${checked.modelName} with sample text and an image…',
          '${checked.modelName} загварыг жишээ бичвэр, зургаар туршиж байна…',
        );
      });
      final result = await setup.start();
      if (!active) return;
      status = result;
      if (!result.started || !result.ready) {
        throw const FormatException('start');
      }
      w.enableDeviceAI(result);
    } catch (error) {
      failure = issue(
        stopping
            ? 'cancelled'
            : error is FormatException
            ? error.message
            : step,
      );
    } finally {
      if (mounted && !closed) {
        setState(() {
          progress = '';
          installing = stopping = false;
        });
      }
    }
  }

  Widget hardware(LocalAiStatus info) {
    Widget metric(String title, String value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 64,
            child: Text(title, style: txt(12, FontWeight.w600, muted)),
          ),
          Expanded(child: Text(value, style: txt(13, FontWeight.w600))),
        ],
      ),
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius(12),
        color: lightSilver,
        border: Border.all(color: line),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            metric(
              'GPU',
              info.gpu.isEmpty
                  ? t('NVIDIA GPU not detected', 'NVIDIA GPU олдсонгүй')
                  : info.gpu,
            ),
            if (info.totalMiB > 0)
              metric(
                'VRAM',
                t(
                  '${_gib(info.freeMiB)} free of ${_gib(info.totalMiB)}',
                  '${_gib(info.totalMiB)}-аас ${_gib(info.freeMiB)} сул',
                ),
              ),
            if (info.cpu.isNotEmpty) metric('CPU', info.cpu),
            if (info.ramMiB > 0) metric('RAM', _gib(info.ramMiB)),
            if (info.diskMiB > 0)
              metric(
                t('Disk', 'Диск'),
                t('${_gib(info.diskMiB)} free', '${_gib(info.diskMiB)} сул'),
              ),
          ],
        ),
      ),
    );
  }

  String advice(LocalAiStatus info) {
    if (!info.windows) {
      return t(
        'Use the Windows desktop app to set up local AI. You can still enter products manually.',
        'Дотоод AI тохируулахын тулд Windows хувилбарыг ашиглана уу. Барааг гараар оруулж болно.',
      );
    }
    if (!info.eligible) {
      return t(
        'GPU setup needs a supported NVIDIA RTX card with at least 6 GB of video memory. You can choose slower CPU setup in Receipts or Add with AI, or use Windows OCR.',
        'GPU горимд 6 ГБ-аас багагүй санах ойтой, дэмжигдсэн NVIDIA RTX карт хэрэгтэй. Орлого эсвэл AI-аар бараа нэмэх хэсэгт CPU горим сонгох, эсвэл Windows OCR ашиглах боломжтой.',
      );
    }
    if (info.started) {
      return t(
        'The GPU test passed. Warehouse loads the model when you read an invoice or translate a product and releases it afterwards.',
        'GPU туршилт амжилттай. Падаан унших эсвэл бараа орчуулах үед загвар ачаалагдаж, дуусахад санах ойг чөлөөлнө.',
      );
    }
    if (info.ready) {
      return t(
        'Use this model for invoice photos, PDFs and product translations on this PC.',
        'Энэ загвараар падааны зураг, PDF уншуулж, барааны мэдээлэл орчуулж болно.',
      );
    }
    if (info.managed && info.needsRuntime) return issue('runtime');
    if (info.canInstall) {
      return t(
        '${_components(info, w)}\n\nDownload about ${_gib(info.downloadMiB)}. Allow ${_gib(info.requiredDiskMiB)} free. Warehouse verifies the files, tests a sample image and text, then enables both tools. No invoice is sent during setup.',
        '${_components(info, w)}\n\nОйролцоогоор ${_gib(info.downloadMiB)} татна. ${_gib(info.requiredDiskMiB)} сул зай шаардлагатай. Файлыг шалгаж, жишээ зураг болон бичвэрээр туршаад хоёр хэрэгслийг идэвхжүүлнэ. Суулгах үед падаан илгээхгүй.',
      );
    }
    if (info.requiredDiskMiB > info.diskMiB) {
      return t(
        'Installation needs ${_gib(info.requiredDiskMiB)} of free disk space. Free some space and check again.',
        'Суулгахад дискэнд ${_gib(info.requiredDiskMiB)} сул зай хэрэгтэй. Зай суллаад дахин шалгана уу.',
      );
    }
    return t(
      'Close other GPU applications to free at least 5,200 MiB of video memory, then check again.',
      'Видео санах ойн сул зайг 5,200 МиБ хүргэхийн тулд GPU ашигладаг бусад програмаа хаагаад дахин шалгана уу.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final info = status;
    final started = info?.started == true && !busy;
    final recommended = info?.eligible == true;
    return PopScope(
      canPop: !installing,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) closed = true;
      },
      child: Dialog(
        insetPadding: const EdgeInsets.all(14),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    tileIcon(
                      started ? Icons.check_rounded : Icons.memory_rounded,
                      started ? teal : indigo,
                    ),
                    gap(12),
                    Expanded(
                      child: Text(
                        t('Local AI', 'Дотоод AI'),
                        style: txt(21, FontWeight.w800),
                      ),
                    ),
                    IconButton(
                      key: const ValueKey('local-ai-close'),
                      onPressed: installing
                          ? null
                          : () => Navigator.pop(context),
                      tooltip: t('Close', 'Хаах'),
                      icon: const Icon(Icons.close_rounded, size: 20),
                    ),
                  ],
                ),
                if (info != null) ...[
                  gap(14),
                  if (info.windows) ...[hardware(info), gap(18)],
                  if (recommended)
                    Text(
                      started
                          ? t(
                              'Enabled on this PC',
                              'Энэ компьютер дээр идэвхтэй',
                            )
                          : t('Recommended model', 'Санал болгох загвар'),
                      style: txt(12, FontWeight.w700, started ? teal : indigo),
                    ),
                  gap(4),
                  Text(
                    recommended
                        ? info.modelName
                        : t(
                            'GPU setup unavailable',
                            'GPU горим ашиглах боломжгүй',
                          ),
                    style: txt(18, FontWeight.w700),
                  ),
                  if (!busy) ...[
                    gap(6),
                    if (started) ...[
                      for (final title in [
                        t('Invoice images and PDFs', 'Падааны зураг болон PDF'),
                        t(
                          'English and Mongolian translation',
                          'Англи, монгол орчуулга',
                        ),
                      ])
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            children: [
                              Icon(
                                Icons.check_circle_rounded,
                                color: teal,
                                size: 17,
                              ),
                              gap(8),
                              Expanded(child: label(title, lines: 2, size: 13)),
                            ],
                          ),
                        ),
                      gap(8),
                    ],
                    Text(advice(info), style: txt(14, FontWeight.w400, muted)),
                  ],
                ],
                if (busy) ...[
                  gap(18),
                  const LinearProgressIndicator(),
                  gap(12),
                  Text(progress, style: txt(13, FontWeight.w500, indigo)),
                  if (!installing && info?.ready == true) ...[
                    gap(8),
                    Text(
                      t(
                        'If you close this window, the test can finish in the background without changing your AI settings.',
                        'Цонхыг хаавал туршилт цаана үргэлжилж, AI тохиргоо хэвээр үлдэнэ.',
                      ),
                      style: txt(12, FontWeight.w400, muted),
                    ),
                  ],
                  if (installing)
                    TextButton(
                      key: const ValueKey('local-ai-cancel'),
                      onPressed: stopping
                          ? null
                          : () {
                              setState(() {
                                stopping = true;
                                progress = t('Stopping…', 'Зогсоож байна…');
                              });
                              setup.cancel();
                            },
                      child: Text(
                        t('Cancel installation', 'Суулгалтыг зогсоох'),
                      ),
                    ),
                ] else ...[
                  if (failure.isNotEmpty) ...[
                    gap(12),
                    Text(failure, style: txt(13, FontWeight.w600, red)),
                  ],
                  gap(18),
                  if (started)
                    FilledButton(
                      onPressed: () => Navigator.pop(context),
                      child: Text(t('Done', 'Дуусгах')),
                    )
                  else if (info != null && info.canInstall)
                    FilledButton.icon(
                      key: const ValueKey('local-ai-install'),
                      icon: const Icon(Icons.download_rounded, size: 19),
                      label: Text(
                        t('Install and start AI', 'AI татаж эхлүүлэх'),
                      ),
                      onPressed: () => check(install: true, launch: true),
                    )
                  else if (info?.ready == true)
                    FilledButton.icon(
                      key: const ValueKey('local-ai-start'),
                      icon: const Icon(Icons.play_arrow_rounded),
                      label: Text(t('Start AI', 'AI эхлүүлэх')),
                      onPressed: () => check(launch: true),
                    ),
                  if (!started || enabled)
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      children: [
                        if (!started)
                          TextButton.icon(
                            key: const ValueKey('local-ai-recheck'),
                            icon: const Icon(Icons.refresh_rounded, size: 18),
                            label: Text(t('Check again', 'Дахин шалгах')),
                            onPressed: () => check(),
                          ),
                        if (enabled)
                          TextButton(
                            key: const ValueKey('local-ai-off'),
                            onPressed: () {
                              w.disableDeviceAI();
                              Navigator.pop(context);
                            },
                            child: Text(t('Turn off AI', 'AI унтраах')),
                          ),
                      ],
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
