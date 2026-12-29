import 'local_ai_setup_stub.dart'
    if (dart.library.io) 'local_ai_setup_io.dart'
    as platform;

typedef LocalAiProgress = void Function(String stage, int bytes);

/// Only the explicit install action downloads software. Probing and starting
/// use this PC's local files and a synthetic model check.
abstract interface class LocalAiSetup {
  factory LocalAiSetup() = platform.LocalAiService;
  Future<LocalAiStatus> probe();
  Future<LocalAiStatus> start();
  Future<LocalAiStatus> install(
    LocalAiProgress progress, {
    required LocalAiStatus approved,
  });
  void cancel();
}

class LocalAiStatus {
  const LocalAiStatus({
    this.windows = false,
    this.eligible = false,
    this.runtime = false,
    this.cuda = false,
    this.managed = false,
    this.model = false,
    this.ready = false,
    this.started = false,
    this.gpu = '',
    this.cpu = '',
    this.ramMiB = 0,
    this.totalMiB = 0,
    this.freeMiB = 0,
    this.diskMiB = 0,
    this.modelId = 'qwen',
    this.modelName = 'Qwen3-VL 4B',
  });

  final bool windows, eligible, runtime, cuda, managed, model, ready, started;
  final String gpu, cpu, modelId, modelName;
  final int ramMiB, totalMiB, freeMiB, diskMiB;

  bool get needsRuntime => !runtime || !cuda;
  int get requiredDiskMiB => (needsRuntime ? 3072 : 0) + (model ? 0 : 3072);
  bool get useCuda13 => RegExp(r'RTX\s+[5-9]\d{3}').hasMatch(gpu);
  int get downloadMiB {
    final runtimeMiB = useCuda13 ? 627 : 750;
    return (needsRuntime ? runtimeMiB : 0) + (model ? 0 : 2818);
  }

  bool get canInstall =>
      windows &&
      eligible &&
      (!model || needsRuntime) &&
      !(managed && needsRuntime) &&
      diskMiB >= requiredDiskMiB;

  /// A device check can become stale while a dialog is open or while CUDA
  /// installs. We may skip files found since then, but never add another
  /// download to the plan the person saw.
  bool allows(LocalAiStatus current) =>
      canInstall &&
      current.eligible &&
      (!current.needsRuntime ||
          (needsRuntime && useCuda13 == current.useCuda13)) &&
      (!model || (current.model && modelId == current.modelId));

  factory LocalAiStatus.fromProbe(Map<String, dynamic> data) {
    int amount(String key) => (data[key] as num?)?.toInt() ?? 0;
    final gemma = data['model'] == true && data['modelId'] == 'gemma';
    final eligible = data['eligible'] == true && amount('totalMiB') >= 5800;
    final runtime = data['runtime'] == true;
    final cuda = runtime && data['cuda'] == true;
    final model = data['model'] == true;
    final ready = eligible && cuda && model && amount('freeMiB') >= 5200;
    return LocalAiStatus(
      windows: true,
      eligible: eligible,
      runtime: runtime,
      cuda: cuda,
      managed: data['managed'] == true,
      model: model,
      ready: ready,
      started: ready && data['started'] == true,
      gpu: data['gpu'] as String? ?? '',
      cpu: data['cpu'] as String? ?? '',
      ramMiB: amount('ramMiB'),
      totalMiB: amount('totalMiB'),
      freeMiB: amount('freeMiB'),
      diskMiB: amount('diskMiB'),
      modelId: gemma ? 'gemma' : 'qwen',
      modelName: gemma ? 'Gemma 4 E2B' : 'Qwen3-VL 4B',
    );
  }
}
