import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_warehouse/ai_setup.dart';
import 'package:oyudent_warehouse/local_runtime.dart';
import 'package:oyudent_warehouse/main.dart';
import 'package:oyudent_warehouse/qwen_download.dart';
import 'package:oyudent_warehouse/stock.dart';

class _FixtureDownloads extends SetupDownloads {
  final requested = <String>[];
  int modelRequests = 0;

  @override
  Future<void> models(DownloadProgress progress) async {
    modelRequests++;
    check();
  }

  @override
  Future<void> download({
    required Uri uri,
    required File file,
    required String digest,
    required int limit,
    required DownloadProgress progress,
  }) async {
    final name = uri.pathSegments.last;
    expect(uri.scheme, 'https');
    expect(uri.host, 'github.com');
    expect(runtimeDigests[name], digest);
    requested.add(name);
    await file.writeAsString('Fixture');
  }
}

Future<void> _extract(File zip, Directory bin) async {
  if (zip.path.contains('cudart-')) return;
  for (final name in [
    'llama-server.exe',
    'llama.dll',
    'ggml.dll',
    'mtmd.dll',
    if (zip.path.contains('cuda-')) 'ggml-cuda.dll',
  ]) {
    await File('${bin.path}/$name').writeAsString('fixture');
  }
}

void main() {
  late Directory root;
  late _FixtureDownloads downloads;
  final steps = <String>[];

  setUp(() async {
    root = await Directory.systemTemp.createTemp('AI setup ');
    downloads = _FixtureDownloads();
    steps.clear();
  });
  tearDown(() async {
    LocalRuntime.active = null;
    downloads.close();
    await root.delete(recursive: true);
  });

  Future<LocalRuntime> install(
    bool preferGpu,
    Future<bool> Function(LocalRuntime) probe,
  ) => AiSetup(
    downloads: downloads,
    probe: probe,
    extract: _extract,
  ).install(
    destination: root,
    preferGpu: preferGpu,
    progress: (name, bytes) => steps.add(name),
  );

  test('CUDA uses both pinned archives and reloads only a tested server', () async {
    final engine = await install(true, (runtime) async {
      expect(await LocalRuntime.installed(root), isNull);
      expect(runtime.cpu, isFalse);
      expect(runtime.environment['OYUDENT_INVOICE_CPU'], '0');
      return true;
    });
    expect(downloads.requested, hasLength(2));
    expect(engine.model, 'qwen');
    expect((await LocalRuntime.installed(root))?.server, engine.server);
    await File(engine.server).writeAsString('modified');
    expect(await LocalRuntime.installed(root), isNull);
  });

  test('failed GPU check switches both workers to CPU', () async {
    final engine = await install(true, (runtime) async => runtime.cpu);
    expect(steps, containsAllInOrder(['test-gpu', 'fallback', 'test-cpu']));
    expect(engine.cpu, isTrue);
    expect(engine.environment['OYUDENT_INVOICE_CPU'], '1');
    expect(engine.model, 'cpu:qwen');
    expect(downloads.requested, hasLength(3));
    final w = Workspace(StockBook.demo());
    w.enableLocalAi(engine);
    expect(w.readerActive, isTrue);
    expect(w.productAI, isTrue);
    expect(w.productModel, 'cpu:qwen');
    expect(w.readerModel, 'qwen');
    expect(w.trainingActive, isFalse);
    w.learning.enabled = true;
    expect(w.trainingActive, isTrue);
  });

  test('CPU-only setup reuses a complete installation on retry', () async {
    final first = await install(false, (_) async => true);
    expect(downloads.requested.single, contains('-cpu-'));
    downloads = _FixtureDownloads();
    final second = await install(false, (_) async => true);
    expect(downloads.requested, isEmpty);
    expect(second.server, first.server);
  });

  test('Verifying a managed setup never starts another download', () async {
    for (final cpu in [true, false]) {
      final engine = LocalRuntime(root, cpu: cpu);
      for (final works in [true, false]) {
        downloads = _FixtureDownloads();
        final check = AiSetup(
          downloads: downloads,
          probe: (runtime) async => works && identical(runtime, engine),
        ).verify(engine, (stage, _) => steps.add(stage));
        if (works) {
          expect(await check, same(engine));
        } else {
          await expectLater(check, throwsFormatException);
        }
        expect(downloads.modelRequests, 0);
        expect(downloads.requested, isEmpty);
        expect(steps.last, cpu ? 'test-cpu' : 'test-gpu');
      }
    }
  });

  test('failed inference leaves the previous runtime selected', () async {
    final first = await install(false, (_) async => true);
    downloads = _FixtureDownloads();
    await expectLater(install(true, (_) async => false), throwsFormatException);
    expect((await LocalRuntime.installed(root))?.server, first.server);
    expect(await root.list().where((e) => e is Directory).length, 1);
  });

  test('cancelled probe never activates an installation', () async {
    await expectLater(
      install(true, (_) async {
        downloads.cancel();
        return true;
      }),
      throwsFormatException,
    );
    expect(await LocalRuntime.installed(root), isNull);
    expect(await root.list().where((e) => e is Directory).length, 0);
  });

  test('missing runtime library prevents reactivation', () async {
    final engine = await install(true, (_) async => true);
    await File('${engine.bin.path}/ggml-cuda.dll').delete();
    expect(await LocalRuntime.installed(root), isNull);
  });

  final windowsCI = Platform.isWindows &&
      Platform.environment['OYUDENT_NODE_TEST'] == '1';

  test(
    'Windows worker readiness, missing files and failed inference',
    () async {
      final probe = await Process.run('pwsh.exe', [
        '-NoProfile',
        '-NonInteractive',
        '-File',
        'tools/test-ai-workers.ps1',
      ]);
      expect(probe.exitCode, 0, reason: '${probe.stdout}\n${probe.stderr}');
    },
    skip: !windowsCI,
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test(
    'Windows can download, verify, extract and start the pinned CPU runtime',
    () async {
      final client = SetupDownloads();
      addTearDown(client.close);
      final name = runtimeDigests.keys.singleWhere((n) => n.contains('-cpu-'));
      final file = File('${root.path}/$name');
      await client.download(
        uri: Uri.https('github.com', '/ggml-org/llama.cpp/releases/download/b13677/$name'),
        file: file,
        digest: runtimeDigests[name]!,
        limit: 50000000,
        progress: (_, _) {},
      );
      await unpackRuntime(file, root);
      final runtime = LocalRuntime(root, cpu: true);
      final names = await root.list().map((f) => f.uri.pathSegments.last).toList();
      expect(await runtime.complete(), isTrue, reason: names.join(', '));
      final result = await Process.run(runtime.server, ['--version']);
      expect(result.exitCode, 0, reason: result.stderr.toString());
    },
    skip: !windowsCI,
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
