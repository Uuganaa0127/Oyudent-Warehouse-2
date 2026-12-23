import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as raster;
import 'package:oyudent_warehouse/pick_photos.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('oyudent/warehouse/photos');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final sample = raster.encodePng(raster.Image(width: 3, height: 2));
  List<Object> response = [];
  setUp(() {
    response = [];
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'pickPhotos');
      expect(call.arguments['maxCount'], 4);
      return response;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));
  test(
    'Windows picker response reads a local file with a Unicode path',
    () async {
      final folder = await Directory.systemTemp.createTemp('oyudent_variant_');
      final file = File('${folder.path}/Шүд A2.png');
      try {
        await file.writeAsBytes(sample);
        response = [file.path];
        final bytes = await pickPhotos();
        expect(bytes.single, orderedEquals(sample));
      } finally {
        if (await file.exists()) await file.delete();
        await folder.delete();
      }
    },
  );
  test(
    'Selection cancellation and invalid, excessive or oversized files',
    () async {
      expect(await pickPhotos(), isEmpty);
      for (final data in [
        [Uint8List(18)],
        List<Uint8List>.filled(5, sample),
        [Uint8List(12 * 1024 * 1024 + 1)],
      ]) {
        response = data;
        await expectLater(pickPhotos(), throwsFormatException);
      }
      response = [sample];
      expect((await pickPhotos()).single, orderedEquals(sample));
    },
  );
}
