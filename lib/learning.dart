import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'match_training.dart';
import 'receipt_draft.dart';
import 'stock.dart';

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

Future<Hardware> checkHardware() async {
  if (!windowsReader) return noGpu;
  try {
    final smi = await Process.run(
      '${Platform.environment['SystemRoot']}/System32/nvidia-smi.exe',
      [
        '--query-gpu=name,memory.total,memory.free',
        '--format=csv,noheader,nounits',
      ],
    ).timeout(const Duration(seconds: 10));
    for (final line in (smi.stdout as String).split('\n')) {
      final cells = line.split(',').map((s) => s.trim()).toList();
      final m = RegExp(r'RTX\s+(\d\d)(\d\d)\b').firstMatch(cells.first);
      if (m == null ||
          cells.length != 3 ||
          int.parse(m[1]!) < 30 ||
          int.parse(m[2]!) < 60 ||
          int.parse(cells[1]) < 5800) {
        continue;
      }
      final memory = int.parse(cells[2]);
      var training = false;
      if (memory >= 512 &&
          await File(_python).exists() &&
          await _worker.exists()) {
        try {
          final probe = await Process.run(_python, [
            '-I',
            '-B',
            '-X',
            'utf8',
            _worker.path,
            '--probe',
          ]).timeout(const Duration(seconds: 35));
          training =
              probe.exitCode == 0 && jsonDecode(probe.stdout)['gpu'] != null;
        } catch (_) {}
      }
      return (reader: memory >= 5200, trainer: training, gpu: cells.first);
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

class MatchLearning {
  bool enabled = false, busy = false, failed = false;
  final Map<String, String> examples = {};
  Map<String, dynamic>? active, previous;
  Process? _process;
  int _epoch = 0;
  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'examples': examples,
    'active': active,
    'previous': previous,
  };
  MatchLearning();
  MatchLearning.fromJson(Map<String, dynamic> json) {
    enabled = json['enabled'] == true;
    examples.addAll(Map<String, String>.from(json['examples'] ?? {}));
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

  bool collect(Iterable<ReceiptRow> rows, StockBook book) {
    if (!enabled) return false;
    final approved = <String, Set<String>>{};
    for (final row in rows) {
      final key = _alias(row);
      if (row.needsReview || key.isEmpty || row.ref.isEmpty) continue;
      final spec = book.variants.where((v) => v.ref == row.ref).singleOrNull;
      if (spec != null) (approved[key] ??= <String>{}).add(spec.id);
    }
    var changed = false;
    for (final e in approved.entries) {
      if (e.value.length != 1 || examples[e.key] == e.value.single) continue;
      examples.remove(e.key);
      examples[e.key] = e.value.single;
      changed = true;
    }
    while (examples.length > 256) {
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

  // Model suggestions are deliberately separate from exact code matches.
  Variant? suggest(ReceiptRow row, StockBook book) {
    final model = active;
    final text = _alias(row);
    if (!enabled || model == null || row.ref.isNotEmpty || text.isEmpty) {
      return null;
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
        .firstOrNull;
    if (row.parent != null && choice?.product.id != row.parent?.id) return null;
    return choice;
  }
}
