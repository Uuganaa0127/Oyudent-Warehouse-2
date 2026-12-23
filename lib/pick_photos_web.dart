import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

Future<List<Uint8List>> pickPhotoBytes(int maxCount, int maxBytes) async {
  final input = web.HTMLInputElement()
    ..type = 'file'
    ..accept = 'image/jpeg,image/png,image/webp,.jpg,.jpeg,.png,.webp'
    ..multiple = true
    ..hidden = true.toJS;
  final result = Completer<web.FileList?>();
  input.onchange = ((web.Event _) {
    if (!result.isCompleted) result.complete(input.files);
  }).toJS;
  input.oncancel = ((web.Event _) {
    if (!result.isCompleted) result.complete(null);
  }).toJS;
  web.document.body!.appendChild(input);
  try {
    input.click();
    final files = await result.future;
    if (files == null || files.length == 0) return [];
    if (files.length > maxCount) {
      throw const FormatException('Choose up to four images.');
    }
    final photos = <Uint8List>[];
    for (var i = 0; i < files.length; i++) {
      final file = files.item(i)!;
      if (file.size > maxBytes) {
        throw const FormatException('Each image must be 12 MiB or smaller.');
      }
      final buffer = await file.arrayBuffer().toDart;
      photos.add(buffer.toDart.asUint8List());
    }
    return photos;
  } finally {
    input.onchange = null;
    input.oncancel = null;
    input.remove();
  }
}
