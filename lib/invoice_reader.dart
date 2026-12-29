import 'dart:convert';
import 'dart:io';

import 'local_runtime.dart';

/// The model result is a draft. When available, retain the independent Windows
/// OCR transcription so that the reviewer can reconcile discrepancies.
typedef InvoiceRead = ({String text, String source, String raw});

bool get _desktop =>
    const bool.fromEnvironment('dart.library.io') && Platform.isWindows;

const _unavailable =
    'Open the Windows desktop app for local invoice recognition, or paste the text.';

Future<String> aiStatus({String model = 'auto'}) async {
  if (!_desktop) return _unavailable;
  try {
    return (await _invoke('status', model: model))['status'] as String;
  } on FormatException catch (error) {
    return error.message;
  } catch (_) {
    return 'Local recognition is unavailable. Paste the invoice text.';
  }
}

Future<String?> readInvoice() async => (await readInvoiceResult())?.text;

/// With no arguments the Windows picker opens and cancellation returns null.
/// Supplying a path is useful for integration tests and local file imports.
/// AI-disabled callers can explicitly request only Windows OCR.
Future<InvoiceRead?> readInvoiceResult({
  String? filePath,
  bool ocrOnly = false,
  String model = 'auto',
}) async {
  if (!_desktop) throw const FormatException(_unavailable);
  final result = await _invoke(
    ocrOnly ? 'ocr' : 'read',
    filePath: filePath,
    model: model,
  );
  if (result['cancelled'] == true) return null;
  final raw = result['raw'] as String;
  final source = result['source'] as String;
  final text = result['text'] as String;
  if (_conflictingHeaders(raw)) {
    throw const FormatException(
      'Different invoice headers detected. Import one invoice at a time or paste verified rows.',
    );
  }
  if (text == raw) return (text: text, source: source, raw: raw);
  if (_conflictingHeaders(text)) {
    if (raw.isEmpty) {
      throw const FormatException(
        'Conflicting invoice details. Check pages individually or paste verified rows.',
      );
    }
    return (text: raw, source: 'Windows OCR - check page headers', raw: raw);
  }
  final headings = RegExp(
    r'^\s*\|?\s*REF\s*\|\s*PRODUCT\s*\|\s*QTY\s*\|',
    caseSensitive: false,
  );
  final lines = const LineSplitter()
      .convert(text)
      .map((s) => s.trim())
      .where(
        (s) =>
            s.isNotEmpty &&
            !headings.hasMatch(s) &&
            !s.startsWith('```') &&
            !RegExp(r'^[\s|:-]+$').hasMatch(s),
      )
      .toList();
  if (!lines.any((s) => s.split('|').length >= 6)) {
    if (raw.isEmpty) {
      throw const FormatException(
        'No invoice rows found. Paste the invoice text.',
      );
    }
    return (text: raw, source: 'Windows OCR - model fallback', raw: raw);
  }
  // Prefer a single literal OCR field over a model spelling of a short name.
  final metadata = <String>[];
  for (final name in ['Invoice', 'Manufacturer', 'Supplier']) {
    final pattern = _header(name);
    final matches = pattern.allMatches(raw);
    final value = matches.firstOrNull?[1]?.trim() ?? '';
    final previous = lines.where(pattern.hasMatch).firstOrNull;
    if (value.isNotEmpty && value.length <= 100) {
      metadata.add('$name: $value');
    } else if (previous != null) {
      metadata.add(previous);
    }
    lines.removeWhere(pattern.hasMatch);
  }
  for (var i = 0; i < lines.length; i++) {
    lines[i] = _restoreReference(lines[i], raw);
  }
  return (text: [...metadata, ...lines].join('\n'), source: source, raw: raw);
}

// A vision model sometimes repeats the literal column heading as a code.
// Restore a missing REF only if all four remaining fields match a unique
// printed row. Otherwise leave it unresolved for the user's review.
String _restoreReference(String line, String raw) {
  final cells = line.split('|').map((s) => s.trim()).toList();
  if (cells.length != 6 ||
      !const {'', 'REF', 'SKU', 'CODE'}.contains(cells.first.toUpperCase()) ||
      cells.skip(2).any((value) => value.isEmpty)) {
    return line;
  }
  final suffix = cells.skip(2).map(RegExp.escape).join(r'[ \t]+');
  final match = RegExp(
    r'^([A-Z0-9][A-Z0-9._/-]+)[ \t]+(.+?)[ \t]+' + suffix + r'$',
    caseSensitive: false,
    multiLine: true,
  ).allMatches(raw);
  if (match.length != 1 || !match.first[1]!.contains(RegExp(r'\d'))) {
    return line;
  }
  cells[0] = match.first[1]!;
  cells[1] = match.first[2]!;
  return cells.join(' | ');
}

RegExp _header(String name) => RegExp(
  '^$name'
  r'[ \t]*:[ \t]*([^\r\n]+)$',
  caseSensitive: false,
  multiLine: true,
);

// Continuation pages must describe the same invoice and currency.
bool _conflictingHeaders(String text) {
  for (final name in ['Invoice', 'Manufacturer', 'Supplier', 'Currency']) {
    final fields = _header(name)
        .allMatches(text)
        .map((match) => match[1]!.trim().toLowerCase())
        .where((value) => value.isNotEmpty)
        .toSet();
    if (fields.length > 1) return true;
  }
  return false;
}

Future<File> _helper() async {
  // A distributed build only loads its own adjacent helper, never the current
  // working directory, which could be controlled by a selected document.
  final root = File(Platform.resolvedExecutable).parent;
  final adjacent = File('${root.path}/assistant/invoice.ps1');
  if (await adjacent.exists()) return adjacent;
  if (!const bool.fromEnvironment('dart.vm.product')) {
    final source = File('assistant/invoice.ps1');
    if (await source.exists()) return source;
  }
  throw const FormatException(
    'The local invoice helper is missing. Extract the entire Windows ZIP, including assistant.',
  );
}

Future<bool> testInvoiceEngine(LocalRuntime engine) async {
  final result = await _invoke('selftest', model: 'qwen', engine: engine);
  return result['ready'] == true && result['cpu'] == engine.cpu;
}

Future<Map<String, dynamic>> _invoke(
  String mode, {
  String? filePath,
  required String model,
  LocalRuntime? engine,
}) async {
  try {
    // The selected document's name and content never enter this command.
    final script = await (await _helper()).readAsString();
    final windows = Platform.environment['SystemRoot'] ?? r'C:\Windows';
    final result = await Process.run(
      '$windows/System32/WindowsPowerShell/v1.0/powershell.exe',
      [
        '-NoLogo',
        '-NoProfile',
        '-NonInteractive',
        '-WindowStyle',
        'Hidden',
        '-STA',
        '-Command',
        script,
      ],
      environment: {
        ...?(engine ?? LocalRuntime.active)?.environment,
        'OYUDENT_READER_MODE': mode,
        'OYUDENT_READER_MODEL': model,
        'OYUDENT_READER_FILE': filePath ?? '',
      },
      stdoutEncoding: utf8,
    );
    if (result.exitCode == 0) {
      final data = jsonDecode(result.stdout as String) as Map<String, dynamic>;
      if (data['error'] is String) {
        throw FormatException(data['error'] as String);
      }
      return data;
    }
  } on FormatException catch (error) {
    if (error.source == null) rethrow;
  } catch (_) {
    // Never expose local filenames or PowerShell diagnostics in the UI.
  }
  throw const FormatException(
    'Windows could not start local recognition. Try again or paste the invoice text.',
  );
}
