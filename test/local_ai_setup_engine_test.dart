import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_warehouse/local_ai_setup.dart';
import 'package:oyudent_warehouse/local_ai_setup_io.dart';
import 'package:oyudent_warehouse/local_ai_setup_stub.dart' as stub;

const _machine = {
  'gpu': 'NVIDIA GeForce RTX 3060',
  'eligible': true,
  'totalMiB': 6144,
  'freeMiB': 5200,
  'diskMiB': 6600,
  'ramMiB': 16384,
};

void main() {
  test('A refreshed setup can skip files, never add a model or runtime', () {
    final clean = LocalAiStatus.fromProbe(_machine);
    final gemma = LocalAiStatus.fromProbe({
      ..._machine,
      'model': true,
      'modelId': 'gemma',
    });
    final runtime = LocalAiStatus.fromProbe({
      ..._machine,
      'runtime': true,
      'cuda': true,
    });
    expect(clean.allows(gemma), isTrue);
    expect(clean.allows(runtime), isTrue);
    expect(gemma.allows(clean), isFalse);
    expect(gemma.allows(runtime), isFalse);
    expect(runtime.allows(clean), isFalse);
    expect(
      clean.allows(LocalAiStatus.fromProbe({..._machine, 'gpu': 'RTX 5060'})),
      isFalse,
    );
    expect(
      LocalAiStatus.fromProbe({..._machine, 'modelId': 'gemma', 'model': false})
          .modelId,
      'qwen',
    );
  });

  test('A supported PC gets just the missing downloads, even when busy', () {
    final empty = LocalAiStatus.fromProbe({..._machine, 'freeMiB': 90});
    expect(empty.canInstall, isTrue);
    expect(empty.ready, isFalse);
    expect(empty.modelId, 'qwen');
    final model = LocalAiStatus.fromProbe({
      ..._machine,
      'model': true,
      'modelId': 'gemma',
    });
    expect(model.modelName, 'Gemma 4 E2B');
    expect(model.downloadMiB, 750);
    final newer = LocalAiStatus.fromProbe({
      ..._machine,
      'gpu': 'NVIDIA GeForce RTX 5060',
      'model': true,
    });
    expect(newer.useCuda13, isTrue);
    expect(newer.downloadMiB, 627);
    expect(model.downloadMiB, lessThan(empty.downloadMiB));
    expect(model.canInstall, isTrue);
    final runtime = LocalAiStatus.fromProbe({
      ..._machine,
      'runtime': true,
      'cuda': true,
    });
    expect(runtime.canInstall, isTrue);
    expect(runtime.downloadMiB + model.downloadMiB, empty.downloadMiB);
    expect(
      runtime.requiredDiskMiB + model.requiredDiskMiB,
      empty.requiredDiskMiB,
    );
  });

  test(
    'Do not install on unsupported hardware or over an installed runtime',
    () async {
      for (final reason in [
        {'eligible': false},
        {'totalMiB': 4096},
        {'diskMiB': 3000},
        {'runtime': true, 'managed': true, 'cuda': false},
      ]) {
        final result = LocalAiStatus.fromProbe({..._machine, ...reason});
        expect(result.canInstall, isFalse);
        expect(result.ready, isFalse);
      }
      final web = stub.LocalAiService();
      expect((await web.probe()).windows, isFalse);
      await expectLater(web.start(), throwsFormatException);
      await expectLater(
        web.install(
          (_, _) => fail('cannot download'),
          approved: const LocalAiStatus(),
        ),
        throwsFormatException,
      );
    },
  );

  test('Ready requires free VRAM and CUDA, started requires an inference', () {
    final installed = {
      ..._machine,
      'runtime': true,
      'model': true,
      'cuda': true,
    };
    final ready = LocalAiStatus.fromProbe(installed);
    expect(ready.ready, isTrue);
    expect(ready.started, isFalse);
    expect(ready.canInstall, isFalse);
    expect(ready.downloadMiB, 0);
    expect(
      LocalAiStatus.fromProbe({...installed, 'started': true}).started,
      isTrue,
    );
    for (final reason in [
      {'freeMiB': 5199},
      {'cuda': false},
      {'model': false},
    ]) {
      final result = LocalAiStatus.fromProbe({
        ...installed,
        'started': true,
        ...reason,
      });
      expect(result.ready, isFalse);
      expect(result.started, isFalse);
    }
  });

  test(
    'The packaged Windows helper probes without starting the model',
    () async {
      final status = await LocalAiSetup().probe();
      expect(status.windows, Platform.isWindows);
      expect(status.started, isFalse);
      if (Platform.isWindows) {
        expect(status.gpu, isNotEmpty);
        expect(status.diskMiB, greaterThan(0));
        expect(status.ramMiB, greaterThan(0));
        expect(status.cpu, isNotEmpty);
      }
    },
  );

  group('Verified runtime staging', () {
    late Directory root;
    late List<int> binaries, cuda;
    List<int> zip(List<String> names) {
      final fixture = Archive();
      for (final name in names) {
        fixture.addFile(ArchiveFile(name, 3, [1, 2, 3]));
      }
      return ZipEncoder().encode(fixture)!;
    }

    setUp(() async {
      root = await Directory.systemTemp.createTemp('warehouse test ');
      binaries = zip([
        'bin/llama-server.exe',
        'bin/ggml-cuda.dll',
        'skip.exe',
        'readme.md',
      ]);
      cuda = zip(['cudart64_12.dll', 'cublas64_12.dll']);
    });
    tearDown(() => root.delete(recursive: true));
    Future<void> install({bool corrupt = false, String? cancelAt}) {
      bool cancelled = false;
      return stageLocalAiRuntime(
        root: root,
        runtimeHash: sha256.convert(binaries).toString(),
        cudaHash: sha256.convert(cuda).toString(),
        load: (name) async => Stream.value(
          name == 'runtime'
              ? binaries
              : corrupt
              ? [9]
              : cuda,
        ),
        cancelled: () => cancelled,
        progress: (stage, _) => cancelled = stage == cancelAt,
      );
    }

    test(
      'Mismatch and cancellation leave no installed or partial files',
      () async {
        await expectLater(install(corrupt: true), throwsFormatException);
        expect(await root.list().toList(), isEmpty);
        for (final stage in ['runtime', 'cuda', 'extract']) {
          await expectLater(install(cancelAt: stage), throwsFormatException);
          expect(await root.list().toList(), isEmpty);
        }
      },
    );
    test(
      'Publish required files once and preserve the existing installation',
      () async {
        await install();
        final installed = await root.list().single as Directory;
        final contents = await installed
            .list()
            .map((item) => item.uri.pathSegments.last)
            .toList();
        expect(
          contents,
          unorderedEquals([
            'llama-server.exe',
            'ggml-cuda.dll',
            'cudart64_12.dll',
            'cublas64_12.dll',
          ]),
        );
        await expectLater(install(), throwsFormatException);
        expect(await installed.exists(), isTrue);
      },
      skip: !Platform.isWindows,
    );
    test('No incomplete or unsafe archive can be published', () async {
      for (final files in [
        ['cublas64_12.dll'],
        ['cudart64_12.dll', 'cublas64_12.dll', '../outside.dll'],
      ]) {
        cuda = zip(files);
        await expectLater(install(), throwsFormatException);
        expect(await root.list().toList(), isEmpty);
      }
    }, skip: !Platform.isWindows);
  });
}
