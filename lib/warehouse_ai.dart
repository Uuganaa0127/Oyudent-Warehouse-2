import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'brand_reader.dart' show brandSearchAvailable;

// Backwards-compatible, read-only import of approved products.
bool get warehouseAiAvailable => brandSearchAvailable;
const _unsupported = 'Use the Windows app to import approved products.';

String _profile(String workspaceId) {
  if (!warehouseAiAvailable) throw const FormatException(_unsupported);
  final root = Platform.environment['LOCALAPPDATA'];
  if (root == null || !RegExp(r'^[A-Za-z]:[\\/]').hasMatch(root)) {
    throw const FormatException('The local application folder is unavailable.');
  }
  final branch = workspaceId.isEmpty
      ? ''
      : '/branches/${sha256.convert(utf8.encode(workspaceId)).toString().substring(0, 24)}';
  return '$root/Oyudent/Warehouse/WarehouseAI$branch';
}

final _photoName = RegExp(r'^[0-9a-f]{64}\.(jpg|png|webp)$');
String _text(dynamic value) => value is String ? value.trim() : '';

/// A caller can supply a user-selected legacy Product-data folder. Read only a
/// reviewed export, never drafts, credentials, sync history or live inventory.
Future<List<Map<String, dynamic>>> warehouseAiApproved({
  String? directory,
  String workspaceId = '',
}) async {
  final data = directory ?? '${_profile(workspaceId)}/Product-data';
  final file = File('$data/Approved.json');
  try {
    if (!await file.exists()) {
      if (directory == null) return [];
      throw const FormatException(
        'Choose a Warehouse AI folder containing Approved.json.',
      );
    }
    if (await file.length() > 64 * 1024 * 1024) {
      throw const FormatException('This approved export exceeds 64 MB.');
    }
    final rows = jsonDecode(await file.readAsString());
    if (rows is! List) {
      throw const FormatException('Expected a list in Approved.json.');
    }
    return [
      for (final row in rows.whereType<Map<String, dynamic>>())
        if (_text(row['approved']).isNotEmpty &&
            row['example'] != true &&
            _text(row['title']).isNotEmpty &&
            _text(row['id']).isNotEmpty)
          _approvedRow(row),
    ];
  } on IOException {
    throw const FormatException('Unable to read the approved products folder.');
  }
}

Map<String, dynamic> _approvedRow(Map<String, dynamic> row) {
  final photos = <String>[];
  if (row['photos'] case final List items) {
    for (final item in items.whereType<Map>().take(10)) {
      final name = _text(item['file']);
      if (_photoName.hasMatch(name)) photos.add(name);
    }
  }
  final variants = <Map<String, dynamic>>[];
  if (row['variants'] case final List items) {
    for (final item in items.whereType<Map>().take(100)) {
      final name = _text(item['photoFile']);
      variants.add({
        for (final key in const [
          'barCode',
          'weight',
          'sizeCode',
          'unitCode',
          'colorCode',
        ])
          key: _text(item[key]),
        'photoFile': photos.contains(name) ? name : '',
      });
    }
  }
  if (variants.isEmpty) {
    variants.add({
      'barCode': _text(row['barcode']),
      'weight': '',
      'sizeCode': '',
      'unitCode': '',
      'colorCode': '',
      'photoFile': '',
    });
  }
  return {
    for (final key in const [
      'id',
      'title',
      'brand',
      'ref',
      'mnName',
      'mn',
      'en',
      'source',
      'approved',
      'barcode',
      'url',
      'category',
      'categoryCode',
      'supplierCode',
      'packaging',
      'dimensions',
      'warehouseProductId',
    ])
      key: _text(row[key]),
    'photos': photos,
    'variants': variants,
  };
}

/// Verify both content and digest, and load only pictures requested for one
/// chosen approval. A renamed or missing picture leaves the item editable.
Future<String?> warehouseAiPhoto(
  String name, {
  String? directory,
  String workspaceId = '',
}) async {
  if (!_photoName.hasMatch(name)) return null;
  final data = directory ?? '${_profile(workspaceId)}/Product-data';
  final file = File('$data/Photos/$name');
  try {
    if (!await file.exists() || await file.length() > 8000000) return null;
    final bytes = await file.readAsBytes();
    if (bytes.length < 12 ||
        sha256.convert(bytes).toString() != name.substring(0, 64)) {
      return null;
    }
    final format = switch (name.split('.').last) {
      'jpg' when bytes[0] == 0xff && bytes[1] == 0xd8 && bytes[2] == 0xff =>
        'jpeg',
      'png'
          when bytes[0] == 137 &&
              ascii.decode(bytes.sublist(1, 4), allowInvalid: true) == 'PNG' =>
        'png',
      'webp'
          when String.fromCharCodes(bytes, 0, 4) == 'RIFF' &&
              String.fromCharCodes(bytes, 8, 12) == 'WEBP' =>
        'webp',
      _ => null,
    };
    return format == null
        ? null
        : 'data:image/$format;base64,${base64Encode(bytes)}';
  } on IOException {
    return null;
  }
}
