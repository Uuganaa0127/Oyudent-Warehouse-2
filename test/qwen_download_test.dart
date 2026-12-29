import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:oyudent_warehouse/qwen_download.dart';

void main() {
  late Directory root;
  late File file;
  const bytes = [71, 71, 85, 70, 37];
  final digest = sha256.convert(bytes).toString();
  setUp(() async {
    root = await Directory.systemTemp.createTemp('weights-check');
    file = File('${root.path}/local.gguf');
  });
  tearDown(() async {
    if (await file.exists()) await file.delete();
    await root.delete();
  });
  Future<void> downloadFrom(
    http.Client client, {
    bool Function()? cancelled,
    void Function(int bytes)? progress,
  }) async {
    addTearDown(client.close);
    bool stopped() => cancelled?.call() ?? false;
    return fetchWeight(
      file: file,
      digest: digest,
      cancelled: stopped,
      load: () async => downloadAiAsset(
        client: client,
        uri: Uri.https('source.example', '/artifact'),
        maxBytes: bytes.length,
        cancelled: stopped,
        progress: progress ?? (_) {},
      ),
    );
  }

  test(
    'An interrupted CDN transfer renews its URL and resumes the same file',
    () async {
      final sent = <String>[], progress = <int>[];
      var attempts = 0;
      Stream<List<int>> interrupted() async* {
        yield bytes.sublist(0, 2);
        throw http.ClientException('lost connection');
      }

      await downloadFrom(
        MockClient.streaming((request, _) async {
          expect(request.method, 'GET');
          expect(request.followRedirects, isFalse);
          expect(request.headers.containsKey('authorization'), isFalse);
          expect(request.headers['accept-encoding'], 'identity');
          sent.add(request.url.host);
          expect(request.headers['range'], attempts == 0 ? isNull : 'bytes=2-');
          if (request.url.host == 'source.example') {
            return http.StreamedResponse(
              const Stream.empty(),
              302,
              headers: {'location': 'https://cdn.example/signed-$attempts'},
            );
          }
          expect(request.url.path, '/signed-$attempts');
          expect(await file.exists(), isFalse);
          if (attempts++ == 0) {
            return http.StreamedResponse(
              interrupted(),
              200,
              contentLength: bytes.length,
            );
          }
          return http.StreamedResponse(
            Stream.value(bytes.sublist(2)),
            206,
            contentLength: 3,
            headers: {'content-range': 'bytes 2-4/5'},
          );
        }),
        progress: progress.add,
      );
      expect(sent, [
        'source.example',
        'cdn.example',
        'source.example',
        'cdn.example',
      ]);
      expect(progress, [bytes.length]);
      expect(await file.readAsBytes(), bytes);
    },
  );
  test(
    'A truncated response can recover when the server ignores Range',
    () async {
      var attempts = 0;
      await downloadFrom(
        MockClient.streaming((request, _) async {
          if (attempts++ == 0) {
            return http.StreamedResponse(
              Stream.value(bytes.sublist(0, 3)),
              200,
              contentLength: bytes.length,
            );
          }
          expect(request.headers['range'], 'bytes=3-');
          return http.StreamedResponse(
            Stream.fromIterable([bytes.sublist(0, 1), bytes.sublist(1)]),
            200,
            contentLength: bytes.length,
          );
        }),
      );
      expect(attempts, 2);
      expect(await file.readAsBytes(), bytes);
    },
  );
  test('Reject insecure redirects, invalid ranges and excessive responses before publication', () async {
    final replies = [
      http.Response('', 302, headers: {'location': 'http://cdn.example/bad'}),
      http.Response(
        '',
        307,
        headers: {'location': 'https://user@cdn.example/bad'},
      ),
      http.Response.bytes(
        bytes,
        206,
        headers: {'content-range': 'bytes 2-6/7'},
      ),
      http.Response.bytes(
        bytes,
        206,
        headers: {'content-range': 'bytes 0-3/7'},
      ),
      http.Response.bytes([...bytes, 1], 200),
      http.Response('', 404),
    ];
    for (final reply in replies) {
      var requests = 0;
      await expectLater(
        downloadFrom(
          MockClient((_) async {
            requests++;
            return reply;
          }),
        ),
        throwsFormatException,
      );
      expect(requests, 1);
      expect(await root.list().toList(), isEmpty);
    }
  });
  test(
    'Retry transient errors twice, never retry after cancellation',
    () async {
      for (final stop in [false, true]) {
        var requests = 0;
        final operation = downloadFrom(
          MockClient((_) async {
            requests++;
            return http.Response('', 503);
          }),
          cancelled: () => stop && requests > 0,
        );
        await expectLater(
          operation,
          stop ? throwsFormatException : throwsA(isA<http.ClientException>()),
        );
        expect(requests, stop ? 1 : 3);
        expect(await root.list().toList(), isEmpty);
      }
    },
  );
  test(
    'An offline fixture is verified before the model file becomes visible',
    () async {
      int requests = 0;
      Future<void> download() => fetchWeight(
        file: file,
        digest: digest,
        cancelled: () => false,
        load: () async {
          expect(await file.exists(), isFalse);
          requests++;
          return Stream.fromIterable([bytes.sublist(0, 2), bytes.sublist(2)]);
        },
      );
      await download();
      expect(await file.readAsBytes(), bytes);
      await download();
      expect(requests, 1);
      await file.writeAsBytes([1, 2, 3]);
      await expectLater(download(), throwsFormatException);
      expect(await file.readAsBytes(), [1, 2, 3]);
      expect(requests, 1);
    },
  );
  test(
    'Failed verification and cancellation leave no partial weights',
    () async {
      for (final cancelled in [true, false]) {
        await expectLater(
          fetchWeight(
            file: file,
            digest: digest,
            cancelled: () => cancelled,
            load: () async => Stream.value([1]),
          ),
          throwsFormatException,
        );
        expect(await root.list().toList(), isEmpty);
      }
    },
  );
}
