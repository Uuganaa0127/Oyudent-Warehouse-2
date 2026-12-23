import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart' show compute, kIsWeb;
import 'package:image/image.dart' as raster;

typedef _Row = Map<String, dynamic>;

String _field(_Row row, String key) => row[key]?.toString().trim() ?? '';

String _folder(String name, String fallback, Set<String> used) {
  var clean = name
      .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f\x7f]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  clean = String.fromCharCodes(clean.runes.take(48))
      .replaceAll(RegExp(r'^[. ]+|[. ]+$'), '');
  if (clean.isEmpty) clean = fallback;
  if (RegExp(
    r'^(con|prn|aux|nul|com[1-9¹²³]|lpt[1-9¹²³])(?:\.|$)',
    caseSensitive: false,
  ).hasMatch(clean)) {
    clean = '_$clean';
  }
  var candidate = clean;
  for (var n = 2; !used.add(candidate.toLowerCase()); n++) {
    candidate = '$clean ($n)';
  }
  return candidate;
}

String _extension(Uint8List bytes) {
  if (bytes.length < 12) throw const FormatException('Incomplete photo.');
  final ext = switch (bytes) {
    [0xff, 0xd8, 0xff, ...] => 'jpg',
    [137, 80, 78, 71, 13, 10, 26, 10, ...] => 'png',
    [82, 73, 70, 70, _, _, _, _, 87, 69, 66, 80, ...] => 'webp',
    _ => throw const FormatException('Use JPEG, PNG or WebP photos.'),
  };
  final decoder = raster.findDecoderForData(bytes);
  final header = decoder?.startDecode(bytes);
  if (header == null || header.width <= 0 || header.height <= 0) {
    throw const FormatException('Unreadable photo.');
  }
  return ext;
}

/// Pure builder for records selected by the review or approved-products UI.
/// Explicit fields prevent local account, session or draft data leaking into
/// an export. Images are decoded from base64 and kept at their original quality.
Uint8List buildProductResearchZip(
  List<Map<String, dynamic>> products, {
  required DateTime createdAt,
}) {
  if (products.isEmpty) {
    throw const FormatException('Select a product to export.');
  }
  final archive = Archive();
  final brandFolders = <String, String>{}, usedBrands = <String>{};
  final usedProducts = <String, Set<String>>{},
      overviews = <String, List<String>>{};
  void write(String path, List<int> bytes, {bool compress = true}) {
    archive.addFile(
      ArchiveFile(path, bytes.length, bytes)
        ..compress = compress
        ..lastModTime = createdAt.millisecondsSinceEpoch ~/ 1000,
    );
  }

  void lines(String name, List<String> data) =>
      write(name, utf8.encode('${data.join('\r\n')}\r\n'));
  String detail(String title, String value) =>
      '$title  ${value.isEmpty ? '—' : value}';
  for (final row in products) {
    String get(String key) => _field(row, key);
    final title = get('title'),
        mnName = get('mnName'),
        ref = get('ref'),
        brand = get('brand');
    final packaging = [
      get('packaging'),
      get('packageSize'),
      get('package'),
    ].firstWhere((v) => v.isNotEmpty, orElse: () => '');
    final dimensions = get('size'), weight = get('weight');
    final folder = brandFolders.putIfAbsent(
      brand.toLowerCase(),
      () => _folder(brand, 'Unbranded', usedBrands),
    );
    final productName = _folder(
      [
        ref,
        title.isNotEmpty ? title : mnName,
      ].where((v) => v.isNotEmpty).join(' - '),
      'Product',
      usedProducts[folder] ??= {},
    );
    final path = '$folder/$productName';
    final photos = <String>[];
    for (final data in (row['photos'] as List? ?? const [])) {
      if (data is! String || data.trim().isEmpty) {
        throw const FormatException('Unreadable product photo.');
      }
      final bytes = base64Decode(data);
      final name =
          'Photos/${(photos.length + 1).toString().padLeft(2, '0')}.${_extension(bytes)}';
      write('$path/$name', bytes, compress: false);
      photos.add(name);
    }
    final meta = {
      'title': title,
      'mnName': mnName,
      'brand': brand,
      'ref': ref,
      'packaging': packaging,
      'dimensions': dimensions,
      'weight': weight,
      'source': get('source'),
      'sourceURL': get('url'),
      'en': get('en'),
      'mn': get('mn'),
      'photos': photos,
      'exportedAt': createdAt.toUtc().toIso8601String(),
    };
    lines('$path/Metadata.json', [
      const JsonEncoder.withIndent('  ').convert(meta),
    ]);
    lines('$path/English.txt', [
      title.isNotEmpty ? title : mnName,
      '',
      get('en'),
      '',
      detail('Brand', brand),
      detail('REF', ref),
      detail('Packaging', packaging),
      detail('Size', dimensions),
      detail('Weight', weight),
      detail('Source', get('source')),
      get('url'),
    ]);
    lines('$path/Mongolian.txt', [
      mnName.isNotEmpty ? mnName : title,
      '',
      get('mn'),
      '',
      detail('Брэнд', brand),
      detail('REF', ref),
      detail('Савлагаа', packaging),
      detail('Хэмжээ', dimensions),
      detail('Жин', weight),
      detail('Эх сурвалж', get('source')),
      get('url'),
    ]);
    (overviews[folder] ??= [brand, '']).addAll([
      productName,
      mnName,
      detail('REF', ref),
      detail('Packaging', packaging),
      detail('Size', dimensions),
      detail('Weight', weight),
      'Photos  ${photos.length}',
      get('url'),
      '',
    ]);
  }
  for (final entry in overviews.entries) {
    lines('${entry.key}/Overview.txt', entry.value);
  }
  final bytes = ZipEncoder().encode(archive, modified: createdAt);
  if (bytes == null) {
    throw const FormatException('Could not create the product archive.');
  }
  return Uint8List.fromList(bytes);
}

Uint8List _build((List<_Row>, DateTime) input) =>
    buildProductResearchZip(input.$1, createdAt: input.$2);

/// Called only after the user presses Export. Exclusive creation protects a
/// previous export even if two windows export during the same millisecond.
Future<String> exportProductResearch(
  List<Map<String, dynamic>> products,
) async {
  if (kIsWeb || !Platform.isWindows) {
    throw UnsupportedError('Product export requires Windows.');
  }
  final home = Platform.environment['USERPROFILE'];
  if (home == null || home.isEmpty) {
    throw const FileSystemException('Cannot locate Documents.');
  }
  final now = DateTime.now();
  final bytes = await compute(_build, (products, now));
  final directory = Directory('$home\\Documents\\Oyudent\\Products');
  await directory.create(recursive: true);
  final stamp = now.toIso8601String().replaceAll(RegExp(r'[:.]'), '-');
  for (var n = 1; ; n++) {
    final suffix = n == 1 ? '' : '-$n';
    final file = File('${directory.path}\\Oyudent-Products-$stamp$suffix.zip');
    try {
      await file.create(exclusive: true);
    } on FileSystemException {
      if (await file.exists()) continue;
      rethrow;
    }
    try {
      await file.writeAsBytes(bytes, flush: true);
      return file.path;
    } on FileSystemException {
      try {
        await file.delete();
      } on FileSystemException {
        /* Keep the original write error. */
      }
      rethrow;
    }
  }
}
