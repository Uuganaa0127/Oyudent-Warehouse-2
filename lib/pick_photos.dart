import 'dart:typed_data';

import 'pick_photos_io.dart'
    if (dart.library.js_interop) 'pick_photos_web.dart';

const _maxPhotos = 4;
const _maxBytes = 12 * 1024 * 1024;
bool _picking = false;

/// Opens the system picker. Call directly from the user's tap so browsers can
/// authorize the chooser. Cancellation returns an empty list. Invalid
/// selections fail as a unit and never silently drop individual files.
Future<List<Uint8List>> pickPhotos() async {
  if (_picking) throw StateError('A photo picker is already open.');
  _picking = true;
  try {
    final photos = await pickPhotoBytes(_maxPhotos, _maxBytes);
    if (photos.length > _maxPhotos) {
      throw const FormatException('Choose up to four images.');
    }
    for (final photo in photos) {
      if (photo.length > _maxBytes) {
        throw const FormatException('Each image must be 12 MiB or smaller.');
      }
      // Native filters and the browser's accept attribute are only hints.
      // Validate actual file signatures before handing data to the decoder.
      if (!_hasImageSignature(photo)) {
        throw const FormatException('Choose JPEG, PNG or WebP images.');
      }
    }
    return photos;
  } finally {
    _picking = false;
  }
}

bool _hasImageSignature(Uint8List bytes) {
  if (bytes.length < 12) return false;
  final data = ByteData.sublistView(bytes);
  return (data.getUint16(0) == 0xffd8 && bytes[2] == 0xff) ||
      (data.getUint32(0) == 0x89504e47 && data.getUint32(4) == 0x0d0a1a0a) ||
      (data.getUint32(0) == 0x52494646 && data.getUint32(8) == 0x57454250);
}
