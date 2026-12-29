import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'match_training.dart';
import 'receipt_draft.dart';
import 'stock.dart';
import 'supplier_review.dart';

bool get windowsReader =>
    const bool.fromEnvironment('dart.library.io') && Platform.isWindows;

typedef Hardware = ({bool reader, bool trainer, String gpu});
const noGpu = (reader: false, trainer: false, gpu: '');

String get _python =>
    Platform.environment['OY_TRAIN_PYTHON'] ??
    '${Platform.environment['USERPROFILE']}/.unsloth/studio/unsloth_studio/Scripts/python.exe';

File get _worker {
  final script = File(
    '${File(Platform.resolvedExecutable).parent.path}/assistant/learn.py',
  );
  if (!const bool.fromEnvironment('dart.vm.product') && !script.existsSync()) {
    return File('assistant/learn.py');
  }
  return script;
}

/// PyTorch is optional. A normal Windows installation can remember exact
/// matches without installing Python or loading this training worker.
Future<bool> checkTrainer() async {
  if (!windowsReader) return false;
  try {
    if (!await File(_python).exists() || !await _worker.exists()) return false;
    final probe = await Process.run(_python, [
      '-I',
      '-B',
      '-X',
      'utf8',
      _worker.path,
      '--probe',
    ]).timeout(const Duration(seconds: 35));
    return probe.exitCode == 0 && jsonDecode(probe.stdout)['gpu'] != null;
  } catch (_) {
    return false;
  }
}

Future<Hardware> checkHardware() async {
  if (!windowsReader) return noGpu;
  try {
    final env = Platform.environment;
    final candidates = [
      if (env['SystemRoot'] != null)
        '${env['SystemRoot']}/System32/nvidia-smi.exe',
      if (env['ProgramFiles'] != null)
        '${env['ProgramFiles']}/NVIDIA Corporation/NVSMI/nvidia-smi.exe',
    ];
    final utility = candidates
        .where((path) => File(path).existsSync())
        .firstOrNull;
    if (utility == null) return noGpu;
    final smi = await Process.run(utility, [
      '--query-gpu=name,memory.total,memory.free',
      '--format=csv,noheader,nounits',
    ]).timeout(const Duration(seconds: 10));
    if (smi.exitCode != 0) return noGpu;
    var gpu = '', memory = -1;
    for (final line in (smi.stdout as String).split('\n')) {
      final cells = line.split(',').map((s) => s.trim()).toList();
      final m = RegExp(r'RTX\s+(\d\d)(\d\d)\b').firstMatch(cells.first);
      if (m == null ||
          cells.length != 3 ||
          int.parse(m[1]!) < 30 ||
          int.parse(m[2]!) < 60 ||
          (int.tryParse(cells[1]) ?? 0) < 5800) {
        continue;
      }
      final available = int.tryParse(cells[2]) ?? -1;
      if (available > memory) {
        memory = available;
        gpu = cells.first;
      }
    }
    if (gpu.isNotEmpty) {
      final training = memory >= 512 && await checkTrainer();
      return (reader: memory >= 5200, trainer: training, gpu: gpu);
    }
  } catch (_) {}
  return noGpu;
}

// Binary character trigrams, shared by training and Dart inference.
Set<int> _features(String s) {
  final result = <int>{};
  final chars = '  $s  '.codeUnits;
  for (var i = 2; i < chars.length; i++) {
    result.add(((chars[i - 2] * 131 + chars[i - 1]) * 131 + chars[i]) % 4096);
  }
  return result;
}

String _alias(ReceiptRow row) {
  final name = row.description.trim().toLowerCase().replaceAll(
    RegExp(r'\s+'),
    ' ',
  );
  if (name.isEmpty || name.length > 320 || row.printedRef.length > 128) {
    return '';
  }
  // Only structured product names, never a whole free-form OCR line.
  if (row.description == row.source) return '';
  return '${row.printedRef.trim().toLowerCase()} $name'.trim();
}

// Keep the printed code separate from the normalized alias. "A B" + "C"
// must not recall a review of "A" + "B C". The target must still belong to
// the same product and manufacturer after the next catalog refresh.
String _identity(ReceiptRow row, Variant spec) => jsonEncode([
  row.printedRef.trim().toLowerCase(),
  spec.product.id,
  brandKey(spec.product.manufacturer),
  spec.ref,
]);

bool _compatible(ReceiptRow row, Variant v, String manufacturer) =>
    (row.parent == null || row.parent!.id == v.product.id) &&
    (manufacturer.trim().isEmpty ||
        sameBrand(manufacturer, v.product.manufacturer));

class MatchLearning {
  final suppliers = SupplierReviews();
  bool enabled = false, busy = false, failed = false;
  final Map<String, String> examples = {};
  // Older GPU examples do not include an identity. They remain available
  // for training, but exact recall requires a new review.
  final Map<String, String> _identities = {};
  Iterable<MapEntry<String, String>> get remembered =>
      examples.entries.where((e) => _identities.containsKey(e.key));
  Map<String, dynamic>? active, previous;
  Process? _process;
  int _epoch = 0;
  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    if (suppliers.isNotEmpty) 'suppliers': suppliers.toJson(),
    'examples': examples,
    'identities': _identities,
    'active': active,
    'previous': previous,
  };
  MatchLearning();
  MatchLearning.fromJson(Map<String, dynamic> json) {
    suppliers.restore(json['suppliers']);
    enabled = json['enabled'] == true;
    examples.addAll(Map<String, String>.from(json['examples'] ?? {}));
    _identities.addAll(Map<String, String>.from(json['identities'] ?? {}));
    active = json['active'];
    previous = json['previous'];
  }
  void stop() {
    enabled = false;
    busy = false;
    _epoch++;
    _process?.kill();
    _process = null;
  }

  void rollback() {
    if (previous == null || busy) return;
    final temp = active;
    active = previous;
    previous = temp;
  }

  bool collect(
    Iterable<ReceiptRow> rows,
    StockBook book, {
    String manufacturer = '',
  }) {
    if (!enabled) return false;
    final approved = <String, Set<(String, String)>>{};
    final pending = <String, List<ReceiptRow>>{};
    for (final row in rows) {
      if (row.needsReview ||
          row.ambiguous ||
          row.ref.isEmpty ||
          _alias(row).isEmpty) {
        continue;
      }
      (pending[row.ref] ??= []).add(row);
    }
    if (pending.isEmpty) return false;
    // Resolve the whole batch in one pass. A duplicated reference can
    // never prove which variant the reviewer picked.
    final targets = <String, Variant?>{};
    for (final spec in book.variants) {
      if (!pending.containsKey(spec.ref)) continue;
      targets[spec.ref] = targets.containsKey(spec.ref) ? null : spec;
    }
    for (final entry in pending.entries) {
      final spec = targets[entry.key];
      if (spec == null) continue;
      for (final row in entry.value) {
        if (!_compatible(row, spec, manufacturer)) continue;
        (approved[_alias(row)] ??= {}).add((spec.id, _identity(row, spec)));
      }
    }
    var changed = false;
    for (final e in approved.entries) {
      if (e.value.length != 1) {
        // Conflicting reviews invalidate any earlier exact suggestion.
        if (examples.remove(e.key) != null) changed = true;
        _identities.remove(e.key);
        continue;
      }
      final (id, identity) = e.value.single;
      if (examples[e.key] == id && _identities[e.key] == identity) continue;
      examples.remove(e.key);
      examples[e.key] = id;
      _identities[e.key] = identity;
      changed = true;
    }
    while (examples.length > 256) {
      _identities.remove(examples.keys.first);
      examples.remove(examples.keys.first);
    }
    return changed;
  }

  Future<Map<String, dynamic>?> _trainOnGpu(
    int job,
    List<Set<int>> features,
    List<int> labels,
    int classes,
  ) async {
    Process? worker;
    try {
      final p = await Process.start(_python, [
        '-I',
        '-B',
        '-X',
        'utf8',
        _worker.path,
      ]);
      worker = p;
      if (job != _epoch) return null;
      _process = p;
      final out = p.stdout.transform(utf8.decoder).join();
      final err = p.stderr.drain<void>();
      p.stdin.write(
        jsonEncode({
          'features': [for (final bits in features) bits.toList()],
          'labels': labels,
        }),
      );
      await p.stdin.close();
      final rc = await p.exitCode.timeout(
        const Duration(seconds: 90),
        onTimeout: () {
          p.kill();
          return -1;
        },
      );
      worker = null;
      await err;
      final response = await out;
      if (job != _epoch || rc != 0) return null;
      final result = jsonDecode(response) as Map<String, dynamic>;
      final weights = result['weights'] as List;
      if (result['tested'] is! int ||
          result['correct'] is! int ||
          result['baseline'] is! int ||
          weights.length != features.length ||
          weights.any(
            (row) =>
                row is! List ||
                row.length != classes ||
                row.any((v) => v is! num || !v.isFinite),
          )) {
        return null;
      }
      return result;
    } catch (_) {
      // Python, PyTorch or the card can disappear after the readiness probe.
      return null;
    } finally {
      worker?.kill();
      if (job == _epoch) _process = null;
    }
  }

  Future<void> train({bool preferGpu = true}) async {
    if (!enabled ||
        examples.isEmpty ||
        !const bool.fromEnvironment('dart.library.io')) {
      return;
    }
    _process?.kill();
    _process = null;
    final job = ++_epoch;
    busy = true;
    failed = false;
    try {
      final rows = examples.keys.toList();
      final classes = examples.values.toSet().toList();
      final features = rows.map(_features).toList();
      final labels = examples.values.map(classes.indexOf).toList();
      final accelerated = preferGpu && windowsReader
          ? await _trainOnGpu(job, features, labels, classes.length)
          : null;
      if (job != _epoch) return;
      final result = accelerated ?? await trainMatchesOnCpu(features, labels);
      if (job != _epoch) return;
      previous = active;
      active = {
        ...result,
        'rows': rows,
        'classes': classes,
        'when': DateTime.now().toIso8601String(),
      };
    } catch (_) {
      if (job == _epoch) failed = true;
    } finally {
      if (job == _epoch) {
        busy = false;
        _process = null;
      }
    }
  }

  // Neither path changes the draft. Only a reviewer can apply a suggestion.
  Variant? suggest(
    ReceiptRow row,
    StockBook book, {
    String manufacturer = '',
    bool useModel = true,
  }) {
    if (!enabled || row.ref.isNotEmpty || row.ambiguous || row.needsReview) {
      return null;
    }
    final text = _alias(row);
    if (text.isEmpty) return null;
    final model = useModel ? active : null;
    if (model == null) {
      final id = examples[text];
      final identity = _identities[text];
      if (id == null || identity == null) return null;
      final spec = book.variants.where((v) => v.id == id).singleOrNull;
      if (spec == null ||
          !_compatible(row, spec, manufacturer) ||
          identity != _identity(row, spec) ||
          book.variants.where((v) => v.ref == spec.ref).singleOrNull != spec) {
        return null;
      }
      return spec;
    }
    final x = _features(text);
    final classes = model['classes'] as List;
    final rows = model['rows'] as List;
    final weights = model['weights'] as List;
    final predictions = List.filled(classes.length, 0.0);
    for (final (i, name) in rows.indexed) {
      final z = _features(name);
      final k = matchKernel(x, z);
      for (var j = 0; j < predictions.length; j++) {
        predictions[j] += (weights[i][j] as num).toDouble() * k;
      }
    }
    final indexes = List.generate(classes.length, (i) => i)
      ..sort((a, b) => predictions[b].compareTo(predictions[a]));
    if (indexes.isEmpty ||
        predictions[indexes.first] < .45 ||
        indexes.length > 1 &&
            predictions[indexes.first] - predictions[indexes[1]] < .16) {
      return null;
    }
    final choice = book.variants
        .where((v) => v.id == classes[indexes.first])
        .singleOrNull;
    if (choice == null || !_compatible(row, choice, manufacturer)) return null;
    return choice;
  }
}
