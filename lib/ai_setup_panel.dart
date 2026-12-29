part of 'main.dart';

class _AiSetupPanel extends StatelessWidget {
  const _AiSetupPanel(this.w, {this.disabled = false, this.changed});

  final Workspace w;
  final bool disabled;
  final VoidCallback? changed;

  @override
  Widget build(BuildContext context) {
    final t = w.t;
    return ListenableBuilder(
      listenable: w,
      builder: (context, _) {
        final engine = w.engine;
        final mode = engine?.cpu == true ? 'CPU' : 'NVIDIA CUDA';
        final ready = engine != null &&
            w.readerActive && w.productAI &&
            w.productModel == engine.model && w.readerModel == 'qwen';
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            gap(10),
            Text(
              ready
                  ? t('Local AI enabled · $mode', 'Дотоод AI асаалттай · $mode')
                  : t(
                      'Set up invoice reading and product translation. First download 3–4 GB from Qwen and llama.cpp. No Python needed.',
                      'Падаан унших, бараа орчуулах AI. Эхний удаа Qwen болон llama.cpp-аас 3–4 ГБ татна. Python шаардлагагүй.',
                    ),
              style: txt(12, FontWeight.w500, ready ? teal : muted),
            ),
            gap(6),
            OutlinedButton.icon(
              key: const ValueKey('qwen-setup'),
              onPressed: disabled || w.checking
                  ? null
                  : () async {
                      final ok = await showDialog<bool>(
                        context: context,
                        barrierDismissible: false,
                        builder: (_) => _AiInstallDialog(w),
                      );
                      if (context.mounted && ok == true) changed?.call();
                    },
              icon: Icon(
                ready ? Icons.refresh_rounded : Icons.download_outlined,
                size: 18,
              ),
              label: Text(
                w.checking
                    ? t('Checking PC…', 'Компьютер шалгаж байна…')
                    : ready
                    ? t('Check or repair AI', 'AI шалгах, засах')
                    : t('Install and enable AI', 'AI суулгаж асаах'),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _AiInstallDialog extends StatefulWidget {
  const _AiInstallDialog(this.w);
  final Workspace w;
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
    unawaited(run());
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
        : name.endsWith('.gguf') ? 'Qwen3-VL 4B' : name;
    setState(() {
      step = switch (name) {
        'unpack' => t('Installing the runtime…', 'AI програм суулгаж байна…'),
        'fallback' => t(
          'GPU test failed. Trying CPU…',
          'GPU шалгалт амжилтгүй. CPU туршиж байна…',
        ),
        'test-cpu' => t('Testing on CPU…', 'CPU дээр туршиж байна…'),
        'test-gpu' => t('Testing NVIDIA CUDA…', 'NVIDIA CUDA шалгаж байна…'),
        _ => bytes == 0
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
      final hardware = await checkHardware();
      if (!mounted) return;
      final runtime = await setup.install(
        preferGpu: hardware.reader,
        progress: progress,
      );
      if (!mounted) return;
      if (w._generation != profile) throw const FormatException('profile');
      w.hardware = hardware;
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
            Text(error.isEmpty ? step : error),
            if (job != null) ...[
              gap(14),
              const LinearProgressIndicator(),
              gap(12),
              Text(
                t(
                  'Keep Warehouse open. The test uses a sample image on this PC. If CUDA is unavailable, Warehouse tries the CPU.',
                  'Програмыг нээлттэй байлгана уу. Энэ компьютер дээр жишээ зургаар шалгана. CUDA ажиллахгүй бол CPU ашиглана.',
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
          TextButton(
            onPressed: () => Navigator.pop(context, done),
            child: Text(t('Close', 'Хаах')),
          ),
          if (!done)
            FilledButton(
              onPressed: run,
              child: Text(t('Retry', 'Дахин оролдох')),
            ),
        ],
      ],
    ),
  );
}
