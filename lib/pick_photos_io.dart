import 'dart:io';

import 'package:flutter/services.dart';

const _channel = MethodChannel('oyudent/warehouse/photos');

Future<List<Uint8List>> pickPhotoBytes(int maxCount, int maxBytes) async {
  final List<Object>? selection;
  try {
    selection = await _channel.invokeListMethod<Object>('pickPhotos', {
      'maxCount': maxCount,
      'maxBytes': maxBytes,
    });
  } on PlatformException catch (error) {
    if (error.code == 'too_many' || error.code == 'too_large') {
      throw FormatException(error.message ?? 'Invalid photo selection.');
    }
    rethrow;
  }
  if (selection == null || selection.isEmpty) return [];
  if (selection.length > maxCount) {
    throw const FormatException('Choose up to four images.');
  }
  final photos = <Uint8List>[];
  for (final item in selection) {
    // Mobile pickers read bytes while they hold temporary access to the URI.
    if (item is Uint8List) {
      photos.add(item);
      continue;
    }
    // Windows returns a filesystem path. Use the same open handle to check
    // length and bound the read, even if the underlying file changes.
    final handle = await File(item as String).open();
    try {
      final length = await handle.length();
      if (length > maxBytes) {
        throw const FormatException('Each image must be 12 MiB or smaller.');
      }
      final bytes = await handle.read(length);
      if (bytes.length != length) {
        throw const FileSystemException('Could not read the complete image.');
      }
      photos.add(bytes);
    } finally {
      await handle.close();
    }
  }
  return photos;
}
