import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/io_client.dart';

import 'local_ai_setup.dart';
import 'qwen_download.dart';

// The release name and digests come from ggml-org/llama.cpp GitHub release
// assets for b13747. Neither a web response nor the invoice controls the URLs.
const _release = 'b13747';
const _cuda12 = (
  version: '12.4',
  runtime: 'ccd61874dd122222896c76fd98f3aa3f3f6da9a67ba7fd66a9251c8e91385538',
  cuda: '8c79a9b226de4b3cacfd1f83d24f962d0773be79f1e7b75c6af4ded7e32ae1d6',
);
const _cuda13 = (
  version: '13.5',
  runtime: '2f4e59336ab3e4e9cc1ab995431312fa2a51dedc458e4d07b490208f169e2132',
  cuda: 'c2bf4cc202bfbaaa7a0b75f5082457c3811326947bb216059b72839d844e9cba',
);

Future<Map<String, dynamic>> _worker(
  String script,
  Map<String, String> environment,
  int seconds,
) async {
  final root = File(Platform.resolvedExecutable).parent;
  var file = File('${root.path}/assistant/$script');
  if (!const bool.fromEnvironment('dart.vm.product') && !await file.exists()) {
    file = File('assistant/$script');
  }
  final windows = Platform.environment['SystemRoot'] ?? r'C:\Windows';
  final process = await Process.start(
    '$windows/System32/WindowsPowerShell/v1.0/powershell.exe',
    [
      '-NoLogo',
      '-NoProfile',
      '-NonInteractive',
      '-WindowStyle',
      'Hidden',
      '-Command',
      await file.readAsString(),
    ],
    workingDirectory: file.absolute.parent.path,
    environment: environment,
  );
  try {
    final output = process.stdout.transform(utf8.decoder).join();
    final errors = process.stderr.drain<void>();
    await process.stdin.close();
    final raw = await output.timeout(Duration(seconds: seconds));
    await errors;
    if (await process.exitCode != 0) throw const FormatException('worker');
    final data = jsonDecode(raw);
    if (data is! Map<String, dynamic> || data.containsKey('error')) {
      throw const FormatException('worker');
    }
    return data;
  } finally {
    process.kill();
  }
}

Future<LocalAiStatus> _check(bool start) async {
  if (!Platform.isWindows) return const LocalAiStatus();
  try {
    return LocalAiStatus.fromProbe(
      await _worker('invoice.ps1', {
        'OYUDENT_READER_MODE': start ? 'start' : 'setup',
        'OYUDENT_READER_MODEL': 'auto',
        'OYUDENT_READER_FILE': '',
      }, start ? 230 : 30),
    );
  } catch (_) {
    throw FormatException(start ? 'start' : 'probe');
  }
}

// Staging on the destination volume lets us publish both archives together
// with a rename. A failed download never changes the existing installation.
Future<void> stageLocalAiRuntime({
  required Directory root,
  required String runtimeHash,
  required String cudaHash,
  required Future<Stream<List<int>>> Function(String stage) load,
  required bool Function() cancelled,
  required LocalAiProgress progress,
}) async {
  void check() {
    if (cancelled()) throw const FormatException('cancelled');
  }

  check();
  final destination = Directory('${root.path}/llama-$_release');
  if (await destination.exists()) throw const FormatException('existing');
  await root.create(recursive: true);
  final stage = await root.createTemp('install-');
  try {
    for (final (name, hash) in [('runtime', runtimeHash), ('cuda', cudaHash)]) {
      progress(name, 0);
      check();
      await fetchWeight(
        file: File('${stage.path}/$name.zip'),
        digest: hash,
        cancelled: cancelled,
        load: () => load(name),
      );
      check();
    }
    progress('extract', 0);
    check();
    final result = await _worker('install-runtime.ps1', {
      'OYUDENT_RUNTIME_STAGE': stage.absolute.path,
    }, 240);
    if (result['ok'] != true) throw const FormatException('download');
    check();
    if (await destination.exists()) throw const FormatException('existing');
    await Directory('${stage.path}/files').rename(destination.path);
  } finally {
    await stage.delete(recursive: true);
  }
}

class LocalAiService implements LocalAiSetup {
  LocalAiService();
  IOClient? _client;
  QwenDownload? _weights;
  bool _cancelled = false;
  static bool _working = false;

  @override
  Future<LocalAiStatus> probe() => _check(false);

  @override
  Future<LocalAiStatus> start() async {
    if (_working) throw const FormatException('busy');
    _working = true;
    try {
      final status = await _check(true);
      if (!status.eligible) throw const FormatException('hardware');
      if (status.needsRuntime) throw const FormatException('runtime');
      if (status.freeMiB < 5200) throw const FormatException('busy');
      if (!status.started) throw const FormatException('start');
      return status;
    } finally {
      _working = false;
    }
  }

  @override
  void cancel() {
    _cancelled = true;
    _client?.close();
    _weights?.cancel();
  }

  void _ensureActive() {
    if (_cancelled) throw const FormatException('cancelled');
  }

  Future<void> _installRuntime(
    LocalAiStatus status,
    LocalAiProgress progress,
  ) async {
    final home = Platform.environment['USERPROFILE'];
    if (home == null || !RegExp(r'^[A-Za-z]:[\\/]').hasMatch(home)) {
      throw const FormatException('disk');
    }
    final build = status.useCuda13 ? _cuda13 : _cuda12;
    final client = _client = IOClient(
      HttpClient()..connectionTimeout = const Duration(seconds: 25),
    );
    // The two published archives vary in relative size across CUDA releases.
    // Bound their combined size so the 2,200 MiB extraction limit and the
    // staged archives fit into the 3 GiB runtime disk check.
    var archiveBytes = 0;
    await stageLocalAiRuntime(
      root: Directory('$home/Oyudent-AI/Runtime'),
      runtimeHash: build.runtime,
      cudaHash: build.cuda,
      progress: progress,
      cancelled: () => _cancelled,
      load: (name) async {
        final prefix = name == 'cuda' ? 'cudart-llama' : 'llama-$_release';
        final file = '$prefix-bin-win-cuda-${build.version}-x64.zip';
        final uri = Uri.https(
          'github.com',
          '/ggml-org/llama.cpp/releases/download/$_release/$file',
        );
        final previous = archiveBytes;
        return downloadAiAsset(
          client: client,
          uri: uri,
          maxBytes: 800 * 1024 * 1024 - previous,
          cancelled: () => _cancelled,
          progress: (bytes) {
            archiveBytes = previous + bytes;
            progress(name, bytes);
          },
        );
      },
    );
  }

  @override
  Future<LocalAiStatus> install(
    LocalAiProgress progress, {
    required LocalAiStatus approved,
  }) async {
    if (_working) throw const FormatException('busy');
    _working = true;
    _cancelled = false;
    try {
      progress('check', 0);
      var status = await probe();
      _ensureActive();
      if (!status.eligible) throw const FormatException('hardware');
      if (!approved.allows(status)) throw const FormatException('changed');
      if (!status.needsRuntime && status.model) return status;
      if (status.managed && status.needsRuntime) {
        throw const FormatException('runtime');
      }
      if (!status.canInstall) throw const FormatException('disk');
      if (status.needsRuntime) {
        final beforeRuntime = status;
        await _installRuntime(status, progress);
        _ensureActive();
        progress('check', 0);
        status = await probe();
        if (status.needsRuntime) throw const FormatException('runtime');
        if (!beforeRuntime.allows(status)) {
          throw const FormatException('changed');
        }
      }
      _ensureActive();
      if (!status.model) {
        if (status.diskMiB < status.requiredDiskMiB) {
          throw const FormatException('disk');
        }
        final weights = _weights = QwenDownload();
        await weights.run(
          (_, step, bytes) =>
              progress(step == 1 ? 'model' : 'projector', bytes),
        );
        _ensureActive();
        progress('check', 0);
        status = await probe();
        if (!status.model) throw const FormatException('download');
      }
      _ensureActive();
      return status;
    } catch (error) {
      _ensureActive();
      if (error is FormatException &&
          const {
            'hardware',
            'disk',
            'runtime',
            'existing',
            'probe',
            'changed',
          }.contains(error.message)) {
        rethrow;
      }
      throw const FormatException('download');
    } finally {
      _client?.close();
      _client = null;
      _weights = null;
      _working = false;
    }
  }
}
