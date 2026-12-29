import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';

bool get canDownloadWeights =>
    const bool.fromEnvironment('dart.library.io') && Platform.isWindows;

// Pin both parts of the same published model. The server only sees a fixed
// model URL. No invoice, catalog data or API credentials are sent.
const modelFiles = {
  'Qwen3VL-4B-Instruct-Q4_K_M.gguf':
      '66358cb18bb6b3b1b6675aa412c7a88ef01d228f481184d13668e5201c730a0a',
  'mmproj-Qwen3VL-4B-Instruct-Q8_0.gguf':
      '30ba2c7dd3127a4561b6cba9d13d0f711c91bdb38742e2f56d73c8cb596bd06d',
};

typedef DownloadProgress = void Function(String name, int received);

Directory get modelFolder {
  final profile = Platform.environment['USERPROFILE'];
  if (profile == null || profile.isEmpty) throw const FormatException('profile');
  return Directory('$profile/Oyudent-AI/Models/Qwen3-VL-4B');
}

class SetupDownloads {
  final _client = HttpClient()..connectionTimeout = const Duration(seconds: 25);
  bool cancelled = false;

  void close() => _client.close(force: true);

  void cancel() {
    cancelled = true;
    close();
  }

  void check() {
    if (cancelled) throw const FormatException('cancelled');
  }

  Future<void> download({
    required Uri uri,
    required File file,
    required String digest,
    required int limit,
    required DownloadProgress progress,
  }) async {
    check();
    final name = file.uri.pathSegments.last;
    progress(name, 0);
    await file.parent.create(recursive: true);
    await fetchWeight(
      file: file,
      digest: digest,
      cancelled: () => cancelled,
      load: () async {
        check();
        final request = await _client.getUrl(uri);
        final response = await request.close().timeout(
          const Duration(seconds: 60),
        );
        if (response.statusCode != HttpStatus.ok ||
            response.redirects.any(
              (r) => r.location.hasScheme && r.location.scheme != 'https',
            )) {
          throw const HttpException('Download unavailable');
        }
        var received = 0, last = 0;
        return response.timeout(const Duration(seconds: 60)).map((chunk) {
          received += chunk.length;
          if (received > limit) throw const FormatException('size');
          if (received - last >= 2000000) {
            last = received;
            progress(name, received);
          }
          return chunk;
        });
      },
    );
    check();
  }

  Future<void> models(DownloadProgress progress) async {
    for (final part in modelFiles.entries) {
      await download(
        uri: Uri.https(
          'huggingface.co',
          '/Qwen/Qwen3-VL-4B-Instruct-GGUF/resolve/main/${part.key}',
        ),
        file: File('${modelFolder.path}/${part.key}'),
        digest: part.value,
        limit: 3000000000,
        progress: progress,
      );
    }
  }
}

Future<void> fetchWeight({
  required File file,
  required String digest,
  required bool Function() cancelled,
  required Future<Stream<List<int>>> Function() load,
}) async {
  Future<bool> matches(File data) async =>
      (await sha256.bind(data.openRead()).first).toString() == digest;
  if (await file.exists()) {
    if (!await matches(file)) throw const FormatException('existing');
    return;
  }
  final folder = await file.parent.createTemp('.qwen-');
  final pending = File('${folder.path}/download.part');
  try {
    final stream = await load();
    final sink = await pending.open(mode: FileMode.write);
    try {
      await for (final chunk in stream) {
        if (cancelled()) throw const FormatException('cancelled');
        await sink.writeFrom(chunk);
      }
      await sink.flush();
    } finally {
      await sink.close();
    }
    if (cancelled()) return;
    if (!await matches(pending)) throw const FormatException('mismatch');
    if (cancelled()) return;
    if (await file.exists()) throw const FormatException('existing');
    await pending.rename(file.path);
  } finally {
    if (await pending.exists()) await pending.delete();
    await folder.delete();
  }
}
