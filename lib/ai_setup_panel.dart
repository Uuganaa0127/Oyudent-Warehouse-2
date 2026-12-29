part of 'main.dart';

class _AiSetupPanel extends StatelessWidget {
  const _AiSetupPanel(this.w, {this.disabled = false, this.changed});

  final Workspace w;
  final bool disabled;
  final VoidCallback? changed;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: w,
    builder: (context, _) {
      final info = w.deviceAI;
      final t = w.t;
      // The CPU installer only supports Qwen. Keep it an explicit choice on
      // PCs without a supported GPU, separate from the automatic GPU flow.
      final offerCpu =
          info != null &&
          info.windows &&
          !info.eligible &&
          w.engine == null &&
          !w.checking;
      return Padding(
        padding: const EdgeInsets.only(top: 10),
        child: offerCpu
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    t(
                      'Optional CPU setup · Qwen3-VL 4B for invoices and translations. Slower than GPU.',
                      'CPU дээр Qwen3-VL 4B суулгаж падаан уншуулах, орчуулах боломжтой. GPU-ээс удаан.',
                    ),
                    style: txt(12, FontWeight.w500, muted),
                  ),
                  gap(6),
                  OutlinedButton.icon(
                    key: const ValueKey('local-ai-cpu'),
                    onPressed: disabled
                        ? null
                        : () async {
                            final ok = await showDialog<bool>(
                              context: context,
                              barrierDismissible: false,
                              builder: (_) => _AiInstallDialog(w),
                            );
                            if (context.mounted && ok == true) changed?.call();
                          },
                    icon: const Icon(Icons.download_rounded, size: 18),
                    label: Text(
                      t(
                        'Install Qwen on CPU · up to 2.8 GiB',
                        'CPU дээр Qwen суулгах · 2.8 GiB хүртэл',
                      ),
                    ),
                  ),
                ],
              )
            : _LocalAIAction(w, disabled: disabled, changed: changed),
      );
    },
  );
}

class _AiInstallDialog extends StatefulWidget {
  const _AiInstallDialog(this.w, {this.existing});
  final Workspace w;
  final LocalRuntime? existing;
  @override
  State<_AiInstallDialog> createState() => _AiInstallDialogState();
}

class _AiInstallDialogState extends State<_AiInstallDialog> {
  AiSetup? job;
  String step = '', error = '';
  bool done = false, cancelling = false;
  String t(String en, String mn) => widget.w.t(en, mn);

  @override
  void initState() {
    super.initState();
    if (widget.existing != null && (widget.w.localAI || widget.w.productAI)) {
      step = t(
        'Qwen3-VL 4B is installed. Check and enable it for both tools without downloading files.',
        'Qwen3-VL 4B суулгасан байна. Файл татахгүйгээр шалгаж, хоёр хэрэгсэлд идэвхжүүлнэ.',
      );
    } else {
      unawaited(run());
    }
  }

  @override
  void dispose() {
    job?.cancel();
    super.dispose();
  }

  void progress(String name, int bytes) {
    if (!mounted || cancelling) return;
    final file = name.startsWith('mmproj')
        ? t('Vision projector', 'Зураг таних хэсэг')
        : name.endsWith('.gguf')
        ? 'Qwen3-VL 4B'
        : name;
    setState(() {
      step = switch (name) {
        'unpack' => t('Installing the runtime…', 'AI програм суулгаж байна…'),
        'test-cpu' => t('Testing on CPU…', 'CPU дээр туршиж байна…'),
        'test-gpu' => t('Testing NVIDIA CUDA…', 'NVIDIA CUDA шалгаж байна…'),
        _ =>
          bytes == 0
              ? t('Checking $file…', '$file шалгаж байна…')
              : '$file · ${bytes ~/ 1000000} MB',
      };
    });
  }

  Future<void> run() async {
    final setup = AiSetup(), w = widget.w;
    final profile = w._generation;
    setState(() {
      job = setup;
      error = '';
      cancelling = false;
      step = t('Checking this PC…', 'Компьютер шалгаж байна…');
    });
    try {
      final existing = widget.existing;
      final runtime = existing == null
          ? await setup.install(preferGpu: false, progress: progress)
          : await setup.verify(existing, progress);
      if (!mounted) return;
      if (w._generation != profile) throw const FormatException('profile');
      w.enableLocalAi(runtime);
      done = true;
      final mode = runtime.cpu ? 'CPU' : 'NVIDIA CUDA';
      step = t(
        'AI ready · $mode. Open a receipt or translate a product to use it.',
        'AI бэлэн · $mode. Падаан унших эсвэл бараа орчуулах боломжтой.',
      );
    } catch (e) {
      if (!mounted) return;
      step = '';
      error = cancelling
          ? t('Setup cancelled.', 'Суулгалтыг цуцаллаа.')
          : switch (e is FormatException ? e.message : '') {
              'existing' => t(
                'An existing model has a different checksum. Move it out of the Qwen3-VL-4B folder and retry. It was left unchanged.',
                'Өмнөх загварын хяналтын дүн зөрлөө. Qwen3-VL-4B хавтаснаас зөөж дахин оролдоно уу.',
              ),
              'inference' => t(
                'The model could not read the test image. Close other programs, free memory and retry.',
                'AI туршилтын зургийг уншиж чадсангүй. Бусад програмыг хааж дахин оролдоно уу.',
              ),
              'busy' => t(
                'Setup is running in another window.',
                'Өөр цонхонд суулгаж байна.',
              ),
              'profile' => t(
                'Reopen Warehouse and sign in again.',
                'Програмыг дахин нээж нэвтэрнэ үү.',
              ),
              _ => t(
                'Could not download, verify or unpack the files. Check internet access and available disk space, then retry.',
                'Файлуудыг татаж шалгах эсвэл задлахад алдаа гарлаа. Интернэт, сул зайг шалгаад дахин оролдоно уу.',
              ),
            };
    } finally {
      if (mounted) setState(() => job = null);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: job == null,
    child: AlertDialog(
      title: Text(t('Local AI', 'Дотоод AI')),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              error.isEmpty ? step : error,
              style: error.isEmpty ? null : txt(13, FontWeight.w600, red),
            ),
            if (job != null) ...[
              gap(14),
              const LinearProgressIndicator(),
              gap(12),
              Text(
                t(
                  'Keep Warehouse open. The test uses a sample image on this PC.',
                  'Програмыг нээлттэй байлгана уу. Энэ компьютер дээр жишээ зургаар шалгана.',
                ),
                style: txt(12, FontWeight.w400, muted),
              ),
            ],
          ],
        ),
      ),
      actions: [
        if (job != null)
          TextButton(
            onPressed: cancelling
                ? null
                : () {
                    setState(() {
                      cancelling = true;
                      step = t('Cancelling…', 'Цуцалж байна…');
                    });
                    job?.cancel();
                  },
            child: Text(t('Cancel', 'Цуцлах')),
          )
        else ...[
          if (widget.w.localAI || widget.w.productAI)
            TextButton(
              onPressed: () {
                widget.w.disableDeviceAI();
                Navigator.pop(context, true);
              },
              child: Text(t('Turn off AI', 'AI унтраах')),
            ),
          TextButton(
            onPressed: () => Navigator.pop(context, done),
            child: Text(t('Close', 'Хаах')),
          ),
          if (!done)
            FilledButton(
              onPressed: run,
              child: Text(
                error.isEmpty
                    ? t('Check and enable', 'Шалгаж идэвхжүүлэх')
                    : t('Retry', 'Дахин оролдох'),
              ),
            ),
        ],
      ],
    ),
  );
}
