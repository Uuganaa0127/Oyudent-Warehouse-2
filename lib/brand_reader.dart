import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as raster;

import 'local_runtime.dart';
import 'qwen_download.dart' show fetchWeight;

part 'brand_reader_memory.dart';
part 'brand_reader_language.dart';

bool get brandSearchAvailable =>
    const bool.fromEnvironment('dart.library.io') && Platform.isWindows;

const _unsupported =
    'Open the Windows desktop app for web search and local GPU translation, or enter the product manually.';

typedef _Row = Map<String, dynamic>;

class BrandLink {
  final String title, url, snippet;
  const BrandLink({required this.title, required this.url, this.snippet = ''});
}

class BrandProduct {
  final String title, brand, ref, source, url, size, weight;
  final List<String> photos;
  const BrandProduct({
    this.title = '',
    this.brand = '',
    this.ref = '',
    this.source = '',
    this.url = '',
    this.size = '',
    this.weight = '',
    this.photos = const [],
  });

  _Row get _facts => {
    'title': title.trim(),
    'brand': brand.trim(),
    'ref': ref.trim(),
    'source': source.trim(),
    'dimensions': size.trim(),
    'packaging': weight.trim(),
  };

  /// Call only on a reviewer's explicit approval. Photos and stock are excluded.
  Map<String, dynamic> approval({
    required String en,
    required String mn,
    required String mnName,
  }) => {
    ..._facts,
    'url': url.trim(),
    'en': en.trim(),
    'mn': mn.trim(),
    'mnName': mnName.trim(),
    'approved': DateTime.now().toUtc().toIso8601String(),
  };
}

class BrandTranslation {
  final String en, mn, mnName, source;
  const BrandTranslation({
    required this.en,
    required this.mn,
    required this.mnName,
    required this.source,
  });
}

/// Write a new reviewed dataset only on explicit export. Deliberately use the
/// local profile, not a roaming or redirected Documents known folder.
Future<String> exportBrandTraining(List<Map<String, dynamic>> approved) async {
  if (!brandSearchAvailable) {
    throw const FormatException(
      'Export reviewed translations from the Windows desktop app.',
    );
  }
  final profile = Platform.environment['USERPROFILE'];
  if (profile == null || !RegExp(r'^[A-Za-z]:[\\/]').hasMatch(profile)) {
    throw const FormatException('The local Documents folder is unavailable.');
  }
  final snapshot = _reviewed(approved).values.toList();
  if (snapshot.isEmpty) {
    throw const FormatException(
      'Approve a complete translation before exporting.',
    );
  }
  final Map<String, String> partitions;
  if (await hasBrandRuntime()) {
    // Warehouse AI 2.9 keeps identical manufacturer references in the
    // same partition even when a translated product has been renamed.
    final split = await _invoke('worker.mjs', {
      'action': 'split',
      'records': _languageRecords(snapshot),
    });
    partitions = {
      'Unsloth-train.jsonl': _jsonl((split['train'] as List).cast<_Row>()),
      'Unsloth-eval.jsonl': _jsonl((split['evaluation'] as List).cast<_Row>()),
    };
  } else {
    partitions = await brandTrainingFiles(snapshot);
  }
  final files = {'Approved-training.jsonl': _jsonl(snapshot), ...partitions};
  final root = Directory('$profile\\Documents\\Oyudent\\Training');
  final stamp = DateTime.now()
      .toIso8601String()
      .split('.')
      .first
      .replaceAll(':', '-');
  try {
    await root.create(recursive: true);
    final folder = await root.createTemp('$stamp-');
    for (final entry in files.entries) {
      final file = File('${folder.path}/${entry.key}');
      await file.create(exclusive: true);
      await file.writeAsString(entry.value, flush: true);
    }
    return folder.path;
  } on FileSystemException {
    throw const FormatException(
      'Export was incomplete. Check space and write access in Documents/Oyudent/Training.',
    );
  }
}

class BrandCatalogue {
  final List<BrandLink> items;
  final String nextUrl, warning;
  const BrandCatalogue(this.items, this.nextUrl, this.warning);
}

Future<List<BrandLink>> findBrandProducts(
  String brand, {
  String query = '',
  String catalogUrl = '',
}) async => (await searchBrandCatalogue(
  brand,
  query: query,
  catalogUrl: catalogUrl,
)).items;

Future<BrandCatalogue> searchBrandCatalogue(
  String brand, {
  String query = '',
  String catalogUrl = '',
  String language = 'auto',
}) async {
  final result = await _invoke('worker.mjs', {
    'action': 'find',
    'brand': brand.trim(),
    'query': query.trim(),
    'catalogUrl': catalogUrl.trim(),
    'language': language,
  });
  return BrandCatalogue(
    [
      for (final row in result['items'])
        BrandLink(
          title: row['title'],
          url: row['url'],
          snippet: row['snippet'],
        ),
    ],
    result['nextUrl'] ?? '',
    result['warning'] ?? '',
  );
}

String? _normalizeImage(String encoded) {
  final bytes = base64Decode(encoded);
  final decoder = raster.findDecoderForData(bytes);
  final size = decoder?.startDecode(bytes);
  if (size == null ||
      size.width * size.height > 16000000 ||
      math.min(size.width, size.height) < 30) {
    return null;
  }
  final image = decoder!.decodeFrame(0);
  if (image == null) return null;
  final smaller = math.max(image.width, image.height) <= 900
      ? image
      : raster.copyResize(
          image,
          width: image.width >= image.height ? 900 : null,
          height: image.height > image.width ? 900 : null,
        );
  return base64Encode(raster.encodeJpg(smaller, quality: 86));
}

Future<BrandProduct> readBrandProduct(
  String url, {
  String brand = '',
  Future<String> Function(Uint8List)? preparePhoto,
}) async {
  final result = await _invoke('worker.mjs', {
    'action': 'inspect',
    'url': url.trim(),
    'brand': brand.trim(),
  });
  final photos = <String>{};
  for (final encoded in (result['photos'] as List).cast<String>()) {
    try {
      final image = preparePhoto == null
          ? await compute(_normalizeImage, encoded)
          : await preparePhoto(base64Decode(encoded));
      if (image != null && image.isNotEmpty) photos.add(image);
    } catch (_) {
      // A damaged or oversized image must not erase the product details.
    }
  }
  return BrandProduct(
    title: result['title'],
    brand: result['brand'],
    ref: result['ref'],
    source: result['source'],
    url: result['url'],
    size: result['size'],
    weight: result['weight'],
    photos: photos.toList(),
  );
}

Future<BrandTranslation> translateBrandProduct(
  BrandProduct product, {
  String model = 'auto',
  List<Map<String, dynamic>> approved = const [],
  List<Map<String, dynamic>> terms = const [],
  bool useAI = true,
}) async {
  final row = product._facts;
  if (product.source.trim().isEmpty) {
    throw const FormatException('Enter verified source details first.');
  }
  final records = _reviewed(approved);
  final exact = records[_key(row)];
  if (exact != null) {
    return BrandTranslation(
      en: exact['en'],
      mn: exact['mn'],
      mnName: exact['mnName'],
      source: 'Approved translation',
    );
  }
  if (!useAI) {
    throw const FormatException(
      'No matching approved translation. Enter it manually or enable local AI.',
    );
  }
  final List<dynamic> messages;
  final int examples;
  if (await hasBrandRuntime()) {
    final response = await _invoke('worker.mjs', {
      'action': 'prompt',
      'item': row,
      'records': _languageRecords(records.values),
      'terms': terms,
    });
    if (response['exact'] case final Map match) {
      return BrandTranslation(
        en: match['en'],
        mn: match['mn'],
        mnName: match['mnName'],
        source: 'Approved translation',
      );
    }
    messages = response['messages'];
    examples = response['examples'];
  } else {
    final related = _related(row, records.values);
    messages = _messages(row, related);
    examples = related.length;
  }
  final data = await _invoke('translate.ps1', messages, model: model);
  final mn = data['mn'];
  if (data['en'] is! String ||
      data['mnName'] is! String ||
      !RegExp('[a-zA-Z]').hasMatch(data['en'])) {
    throw const FormatException(
      'The model did not return complete product details. Enter them manually.',
    );
  }
  if (mn is! String || !RegExp('[А-Яа-яЁёҮүӨө]').hasMatch(mn)) {
    throw const FormatException(
      'The model did not return a Mongolian translation. Enter it manually.',
    );
  }
  // Warehouse AI's terminology cleanup repairs mixed-case model output on
  // known words. It preserves acronyms, manufacturer names and model codes.
  final input = '${product.title} ${product.source}'.toLowerCase();
  final vocabulary = <String>{
    for (final entry in _glossary.entries)
      if (input.contains(entry.key)) ...entry.value.toLowerCase().split(' '),
    for (final term in terms)
      if (input.contains(_norm(term['en']).toLowerCase()))
        ..._norm(term['mn']).toLowerCase().split(' '),
  };
  String normalizeCase(String text) =>
      text.replaceAllMapped(RegExp('[А-Яа-яЁёӨөҮү]+'), (match) {
        final word = match[0]!;
        if (!vocabulary.contains(word.toLowerCase()) ||
            word == word.toUpperCase()) {
          return word;
        }
        return word[0] + word.substring(1).toLowerCase();
      });
  return BrandTranslation(
    en: data['en'],
    mn: normalizeCase(mn),
    mnName: normalizeCase(data['mnName']),
    source:
        data['source'] +
        (examples == 0 ? '' : ' · $examples reviewed example(s)'),
  );
}

Future<Directory> _helpers() async {
  final root = File(Platform.resolvedExecutable).parent;
  final bundled = Directory('${root.path}/assistant/brand');
  if (await bundled.exists()) return bundled;
  if (!const bool.fromEnvironment('dart.vm.product')) {
    final local = Directory('assistant/brand');
    if (await local.exists()) return local.absolute;
  }
  throw const FormatException(
    'Product assistant files are missing. Enter details manually.',
  );
}

// Matches Warehouse AI's Find-Node.cmd. This download is strictly opt-in.
const _nodeSha =
    '48d1892809ac34d21aed7b21b3fbf6d6a4273b34a6637215e02f2d8fcefcb38e';
const _nodeEnv = {
  'NODE_OPTIONS': '',
  'NODE_PATH': '',
  'BRAVE_SEARCH_API_KEY': '',
};

String? get _runtimeFolder {
  final local = Platform.environment['LOCALAPPDATA'];
  if (local == null || !RegExp(r'^[a-zA-Z]:[\\/]').hasMatch(local)) return null;
  return '$local/Oyudent/Warehouse/brand';
}

Future<bool> hasBrandRuntime() async {
  if (!brandSearchAvailable) return false;
  try {
    await _node(await _helpers());
    return true;
  } on FormatException {
    return false;
  } on IOException {
    return false;
  }
}

Future<void> installBrandRuntime() async {
  if (!brandSearchAvailable) throw const FormatException(_unsupported);
  if (await hasBrandRuntime()) return;
  final folder = _runtimeFolder;
  if (folder == null) {
    throw const FormatException('The local application folder is unavailable.');
  }
  final file = File('$folder/runtime/node-v24.24.0.exe');
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 25);
  try {
    await file.parent.create(recursive: true);
    await fetchWeight(
      file: file,
      digest: _nodeSha,
      cancelled: () => false,
      load: () async {
        final request = await client.getUrl(
          Uri.https('nodejs.org', '/dist/v24.24.0/win-x64/node.exe'),
        );
        request.followRedirects = false;
        final reply = await request.close().timeout(
          const Duration(seconds: 45),
        );
        if (reply.statusCode != HttpStatus.ok) {
          throw const HttpException('Download unavailable');
        }
        var size = 0;
        return reply.timeout(const Duration(seconds: 45)).map((chunk) {
          size += chunk.length;
          if (size > 180000000) throw const FormatException('size');
          return chunk;
        });
      },
    );
  } on FormatException {
    throw const FormatException(
      'The Node.js file did not pass verification. It was not started.',
    );
  } on TimeoutException {
    throw const FormatException('Node.js download timed out. Try again later.');
  } on IOException {
    throw const FormatException(
      'Could not save Node.js. Check the network and local application folder or install Node.js 22+ manually.',
    );
  } finally {
    client.close(force: true);
  }
}

Future<bool> _compatibleNode(String path) async {
  try {
    if (!await File(path).exists()) return false;
    final result = await Process.run(path, [
      '--version',
    ], environment: _nodeEnv).timeout(const Duration(seconds: 5));
    final major = RegExp(r'^v(\d+)\.').firstMatch(result.stdout.toString())?[1];
    return result.exitCode == 0 && major != null && int.parse(major) >= 22;
  } on IOException {
    return false;
  } on TimeoutException {
    return false;
  }
}

Future<String> brandNodeExecutable() async => _node(await _helpers());

Future<String> _node(Directory helpers) async {
  final env = Platform.environment;
  final configured = env['OY_NODE'];
  if (configured != null &&
      RegExp(r'^[a-zA-Z]:[\\/]').hasMatch(configured) &&
      await _compatibleNode(configured)) {
    return configured;
  }
  final dirs = [
    helpers.path,
    if (env['ProgramFiles'] != null) '${env['ProgramFiles']}/nodejs',
    ...?env['PATH']?.split(';'),
  ];
  for (final dir in dirs.toSet()) {
    if (!RegExp(r'^[a-zA-Z]:[\\/]').hasMatch(dir)) continue;
    final exe = File('$dir/node.exe');
    if (await _compatibleNode(exe.path)) return exe.path;
  }
  // Accept the pinned portable runtime from the new app or its own cache.
  for (final folder in [?_runtimeFolder, helpers.path]) {
    if (!RegExp(r'^[a-zA-Z]:[\\/]').hasMatch(folder)) continue;
    final runtime = File('$folder/runtime/node-v24.24.0.exe');
    if (!await runtime.exists()) continue;
    final digest = await sha256.bind(runtime.openRead()).first;
    if (digest.toString() == _nodeSha) {
      return runtime.path;
    }
  }
  throw const FormatException(
    'Local web search requires Node.js 22 or newer. Enter product details manually.',
  );
}

/// Checks local files and GPU readiness without loading a model. The same
/// worker resolves paths for the status panel and the actual translation.
Future<Map<String, dynamic>> brandModelStatus(
  String model, {
  LocalRuntime? engine,
}) => _invoke('translate.ps1', const [], model: model, probe: true, engine: engine);

/// Choosing a GGUF only stores a reference. Never copy, delete, install or
/// modify a model. The absolute path is passed as data, never a shell command.
Future<String?> pickBrandModel() async {
  if (!brandSearchAvailable) throw const FormatException(_unsupported);
  final windows = Platform.environment['SystemRoot'] ?? r'C:\Windows';
  final result = await Process.run(
    '$windows/System32/WindowsPowerShell/v1.0/powershell.exe',
    [
      '-NoProfile',
      '-STA',
      '-NonInteractive',
      '-WindowStyle',
      'Hidden',
      '-Command',
      r'''
      $ErrorActionPreference='Stop'
      Add-Type -AssemblyName System.Windows.Forms
      [Console]::OutputEncoding=[Text.UTF8Encoding]::new($false)
      $dialog=[Windows.Forms.OpenFileDialog]::new()
      try {
        $dialog.Title='Choose an installed GGUF text model'
        $dialog.Filter='Text model (*.gguf)|*.gguf'
        $dialog.CheckFileExists=$true
        if($dialog.ShowDialog() -eq [Windows.Forms.DialogResult]::OK) {
          [Console]::Out.Write($dialog.FileName)
        }
      } finally { $dialog.Dispose() }
    ''',
    ],
    stdoutEncoding: utf8,
  );
  if (result.exitCode != 0) {
    throw const FormatException('Unable to open the file chooser.');
  }
  final path = result.stdout as String;
  if (path.isEmpty) return null;
  if (!RegExp(r'^[a-zA-Z]:[\\/]').hasMatch(path) ||
      !path.toLowerCase().endsWith('.gguf')) {
    throw const FormatException('Choose a GGUF on a local drive.');
  }
  final info = await brandModelStatus(path);
  if (info['id'] != path) {
    throw const FormatException(
      'Select a complete GGUF text model, not a projector or split file.',
    );
  }
  return path;
}

Future<_Row> _invoke(
  String script,
  Object data, {
  String model = 'auto',
  bool probe = false,
  LocalRuntime? engine,
}) async {
  if (!brandSearchAvailable) throw const FormatException(_unsupported);
  final translation = script == 'translate.ps1';
  final helpers = await _helpers();
  final file = File('${helpers.path}/$script');
  if (!await file.exists()) {
    throw const FormatException(
      'Missing assistant files. Enter product details manually.',
    );
  }
  final windows = Platform.environment['SystemRoot'] ?? r'C:\Windows';
  Process? proc;
  try {
    // Only application-owned code enters arguments. The translation worker
    // clears its Unicode JSON input before launching any other processes.
    final input = jsonEncode(data);
    if (translation && input.length > 30000) {
      throw const FormatException(
        'Shorten the source details before translating.',
      );
    }
    final process = proc = await Process.start(
      translation
          ? '$windows/System32/WindowsPowerShell/v1.0/powershell.exe'
          : await _node(helpers),
      translation
          ? [
              '-NoProfile',
              '-NonInteractive',
              '-WindowStyle',
              'Hidden',
              '-Command',
              await file.readAsString(),
            ]
          : [file.path],
      workingDirectory: helpers.path,
      environment: translation
          ? {
              ...?(engine ?? LocalRuntime.active)?.environment,
              'OYUDENT_READER_MODEL': model,
              'OYUDENT_TRANSLATE_JSON': input,
              'OYUDENT_BRAND_PROBE': probe ? '1' : '0',
            }
          : _nodeEnv,
    );
    final stdout = process.stdout.transform(utf8.decoder).join();
    final stderr = process.stderr.drain<void>();
    if (!translation) process.stdin.add(utf8.encode(input));
    await process.stdin.close();
    final output = await stdout.timeout(
      Duration(
        seconds: probe
            ? 20
            : translation
            ? 900
            : 65,
      ),
    );
    await stderr;
    if (await process.exitCode != 0 || output.isEmpty) {
      throw const FormatException(
        'The product assistant could not start. Check the local runtime.',
      );
    }
    final result = jsonDecode(output) as _Row;
    if (result['error'] != null) throw FormatException(result['error']);
    return result;
  } on TimeoutException {
    throw const FormatException(
      'The product assistant timed out. Try a direct link or enter details manually.',
    );
  } on IOException {
    throw const FormatException(
      'The local assistant could not run. Enter product details manually.',
    );
  } finally {
    proc?.kill();
  }
}
