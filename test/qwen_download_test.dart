import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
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
