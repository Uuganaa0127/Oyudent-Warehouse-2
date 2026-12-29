import 'dart:io';

import 'brand_reader.dart';
import 'invoice_reader.dart';
import 'local_runtime.dart';
import 'qwen_download.dart';

Future<bool> _testEngine(LocalRuntime engine) async {
  try {
    final product = await brandModelStatus(engine.model, engine: engine);
    return product['ready'] == true &&
        product['cpu'] == engine.cpu &&
        await testInvoiceEngine(engine);
  } on FormatException {
    return false;
  } on IOException {
    return false;
  }
}

class AiSetup {
  AiSetup({
    SetupDownloads? downloads,
    this.probe = _testEngine,
    this.extract = unpackRuntime,
  }) : downloads = downloads ?? SetupDownloads();

  final SetupDownloads downloads;
  final Future<bool> Function(LocalRuntime) probe;
  final Future<void> Function(File, Directory) extract;

  void cancel() => downloads.cancel();

  /// Recheck the installed pair without entering the download or fallback path.
  Future<LocalRuntime> verify(
    LocalRuntime runtime,
    DownloadProgress progress,
  ) async {
    try {
      downloads.check();
      progress(runtime.cpu ? 'test-cpu' : 'test-gpu', 0);
      final works = await probe(runtime);
      downloads.check();
      if (!works) throw const FormatException('inference');
      return runtime;
    } finally {
      downloads.close();
    }
  }

  Future<LocalRuntime> install({
    required bool preferGpu,
    required DownloadProgress progress,
    Directory? destination,
  }) async {
    final root = destination ?? LocalRuntime.home;
    await root.create(recursive: true);
    final lock = await File('${root.path}/setup.lock').open(mode: FileMode.append);
    try {
      try {
        await lock.lock();
      } on FileSystemException {
        throw const FormatException('busy');
      }
      final existing = await LocalRuntime.installed(root);
      await downloads.models(progress);
      downloads.check();
      for (final cpu in [if (preferGpu) false, true]) {
        if (cpu && preferGpu) progress('fallback', 0);
        if (existing != null && existing.cpu == cpu) {
          progress(cpu ? 'test-cpu' : 'test-gpu', 0);
          final works = await probe(existing);
          downloads.check();
          if (works) return existing;
        }
        final runtime = await _stage(root, cpu, progress);
        if (runtime != null) return runtime;
      }
      throw const FormatException('inference');
    } finally {
      await lock.close();
      downloads.close();
    }
  }

  Future<LocalRuntime?> _stage(
    Directory root,
    bool cpu,
    DownloadProgress progress,
  ) async {
    downloads.check();
    final bin = await root.createTemp('b13677-');
    final runtime = LocalRuntime(bin, cpu: cpu);
    var activated = false;
    try {
      for (final part in runtimeDigests.entries) {
        if (cpu != part.key.contains('-cpu-')) continue;
        final archive = File('${bin.path}/${part.key}');
        await downloads.download(
          uri: Uri.https(
            'github.com',
            '/ggml-org/llama.cpp/releases/download/b13677/${part.key}',
          ),
          file: archive,
          digest: part.value,
          limit: 500000000,
          progress: progress,
        );
        downloads.check();
        progress('unpack', 0);
        await extract(archive, bin);
        await archive.delete();
        downloads.check();
      }
      if (!await runtime.complete()) return null;
      progress(cpu ? 'test-cpu' : 'test-gpu', 0);
      final works = await probe(runtime);
      downloads.check();
      if (!works) return null;
      await runtime.activate();
      activated = true;
      return runtime;
    } finally {
      if (!activated) await bin.delete(recursive: true);
    }
  }
}
