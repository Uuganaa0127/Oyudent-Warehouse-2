import 'dart:io';

import 'package:flutter/services.dart';

const _channel = MethodChannel('oyudent/warehouse/labels');
bool get canExportLabel => Platform.isWindows;

Future<bool> exportLabelDocument(
  String name,
  String document, {
  required bool preview,
}) async {
  if (!canExportLabel) {
    throw UnsupportedError('Label files require Windows or web.');
  }
  if (preview) {
    // The HTML preview is unique to this operation, so multiple labels can be
    // open at once. No app data or file paths are passed to a shell command.
    final folder = await Directory.systemTemp.createTemp('oyudent-print-');
    final file = File('${folder.path}${Platform.pathSeparator}label.html');
    await file.writeAsString(document, flush: true);
    await _channel.invokeMethod<void>('previewLabel', file.path);
    return true;
  }
  final path = await _channel.invokeMethod<String>('chooseLabelPath', name);
  if (path == null) return false;
  if (!path.toLowerCase().endsWith('.html')) {
    throw const FormatException('Expected an HTML path.');
  }
  await File(path).writeAsString(document, flush: true);
  return true;
}
