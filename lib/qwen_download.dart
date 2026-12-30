import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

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

// Always start a retry at the public release URL, since a CDN link can expire.
// Do not forward cookies, warehouse credentials or other request headers.
Future<http.StreamedResponse> _openAsset(
  http.Client client,
  Uri uri,
  int offset,
  bool Function() cancelled,
  Set<String>? allowedHosts,
) async {
  for (var hop = 0; hop <= 5; hop++) {
    if (cancelled()) throw const FormatException('cancelled');
    if (uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        (allowedHosts != null &&
            (uri.port != 443 || !allowedHosts.contains(uri.host)))) {
      throw const FormatException('download');
    }
    final request = http.Request('GET', uri)
      ..followRedirects = false
      ..headers['accept-encoding'] = 'identity';
    if (offset > 0) request.headers['range'] = 'bytes=$offset-';
    final response = await client
        .send(request)
        .timeout(const Duration(seconds: 60));
    final code = response.statusCode;
    if (code == HttpStatus.ok || code == HttpStatus.partialContent) {
      return response;
    }
    await response.stream.listen(null, onError: (_) {}).cancel();
    final location = response.headers['location'];
    if (location != null && const {301, 302, 303, 307, 308}.contains(code)) {
      uri = uri.resolve(location);
      continue;
    }
    if (const {408, 429, 500, 502, 503, 504}.contains(code)) {
      throw http.ClientException('Temporarily unavailable');
    }
    throw const FormatException('download');
  }
  throw const FormatException('download');
}

/// Resume an interrupted transfer in-place. The final SHA-256 pin still covers
/// the entire file, including bytes received before any interruption.
Stream<List<int>> downloadAiAsset({
  required http.Client client,
  required Uri uri,
  required int maxBytes,
  required bool Function() cancelled,
  required void Function(int bytes) progress,
  Set<String>? allowedHosts,
}) async* {
  int received = 0, reported = 0;
  int? total;
  for (var attempt = 0; ; attempt++) {
    try {
      final reply = await _openAsset(
        client,
        uri,
        received,
        cancelled,
        allowedHosts,
      );
      int? length = reply.contentLength;
      var skip = received;
      if (reply.statusCode == HttpStatus.partialContent) {
        final match = RegExp(r'^bytes (\d+)-(\d+)/(\d+)$')
            .firstMatch(reply.headers['content-range'] ?? '');
        if (match == null || int.tryParse(match[1]!) != received) {
          throw const FormatException('range');
        }
        final end = int.parse(match[2]!);
        final size = int.parse(match[3]!);
        if (end != size - 1 ||
            end < received ||
            length != null && length != size - received) {
          throw const FormatException('range');
        }
        length = size;
        skip = 0;
      }
      if (length != null) {
        if (length > maxBytes || (total != null && total != length)) {
          throw const FormatException('size');
        }
        total = length;
      }
      await for (final chunk in reply.stream.timeout(
        const Duration(seconds: 60),
      )) {
        if (cancelled()) throw const FormatException('cancelled');
        // Some CDNs return a full 200 response even for a Range request.
        if (skip >= chunk.length) {
          skip -= chunk.length;
          continue;
        }
        final next = skip == 0 ? chunk : chunk.sublist(skip);
        skip = 0;
        received += next.length;
        if (received > (total ?? maxBytes)) throw const FormatException('size');
        yield next;
        if (received - reported >= 2000000) {
          reported = received;
          progress(received);
        }
      }
      if (total != null && received < total) {
        throw http.ClientException('Incomplete download');
      }
      if (received != reported) progress(received);
      return;
    } catch (error) {
      if (cancelled()) throw const FormatException('cancelled');
      if (attempt >= 2 ||
          error is! http.ClientException &&
              error is! TimeoutException &&
              error is! SocketException) {
        rethrow;
      }
      await Future<void>.delayed(Duration(milliseconds: 350 << attempt));
    }
  }
}

typedef DownloadProgress = void Function(String name, int received);

Directory get modelFolder {
  final profile = Platform.environment['USERPROFILE'];
  if (profile == null || profile.isEmpty) {
    throw const FormatException('profile');
  }
  return Directory('$profile/Oyudent-AI/Models/Qwen3-VL-4B');
}

class SetupDownloads {
  final _client = IOClient(
    HttpClient()..connectionTimeout = const Duration(seconds: 25),
  );
  bool cancelled = false;

  void close() => _client.close();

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
      load: () async => downloadAiAsset(
        client: _client,
        uri: uri,
        maxBytes: limit,
        cancelled: () => cancelled,
        progress: (bytes) => progress(name, bytes),
      ),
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

/// Preserve the two-stage progress reported by the pre-login setup dialog.
class QwenDownload extends SetupDownloads {
  Future<void> run(
    void Function(String name, int step, int received) progress,
  ) async {
    try {
      await models((name, bytes) {
        progress(name, name == modelFiles.keys.first ? 1 : 2, bytes);
      });
    } finally {
      close();
    }
  }
}

Future<String> _savedDigest(String path) => Isolate.run(
  () async => (await sha256.bind(File(path).openRead()).first).toString(),
);

Future<void> fetchWeight({
  required File file,
  required String digest,
  required bool Function() cancelled,
  required Future<Stream<List<int>>> Function() load,
}) async {
  if (cancelled()) throw const FormatException('cancelled');
  if (await file.exists()) {
    if (await _savedDigest(file.path) != digest) {
      throw const FormatException('existing');
    }
    if (cancelled()) throw const FormatException('cancelled');
    return;
  }
  final folder = await file.parent.createTemp('.qwen-');
  final pending = File('${folder.path}/download.part');
  try {
    final stream = await load();
    final sink = await pending.open(mode: FileMode.write);
    try {
      // Hash in the same pass that writes to staging. Never buffer the whole
      // model or read the multi-gigabyte download off disk a second time.
      final actual = await sha256
          .bind(
            stream.asyncMap((chunk) async {
              if (cancelled()) throw const FormatException('cancelled');
              await sink.writeFrom(chunk);
              return chunk;
            }),
          )
          .first;
      if (actual.toString() != digest) throw const FormatException('mismatch');
      await sink.flush();
    } finally {
      await sink.close();
    }
    if (cancelled()) throw const FormatException('cancelled');
    if (await file.exists()) throw const FormatException('existing');
    await pending.rename(file.path);
  } finally {
    if (await pending.exists()) await pending.delete();
    await folder.delete();
  }
}
