import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

/// Squared cosine similarity on binary character trigram vectors.
double matchKernel(Set<int> a, Set<int> b) {
  var common = 0;
  for (final bit in a) {
    if (b.contains(bit)) common++;
  }
  return common * common / (a.length * b.length);
}

// Send only feature indices and anonymous class labels to the background
// isolate. Capturing MatchLearning would include its process and history.
Future<Map<String, dynamic>> trainMatchesOnCpu(
  List<Set<int>> features,
  List<int> labels,
) => Isolate.run(() => _train(features, labels));

Map<String, dynamic> _train(List<Set<int>> features, List<int> labels) {
  final n = labels.length;
  final classes = labels.toSet().length;
  if (n < 1 ||
      n > 256 ||
      features.length != n ||
      labels.any((label) => label < 0 || label >= classes) ||
      features.any(
        (bits) =>
            bits.isEmpty ||
            bits.length > 1100 ||
            bits.any((bit) => bit < 0 || bit >= 4096),
      )) {
    throw const FormatException('Invalid matcher examples');
  }
  final kernel = List.generate(n, (_) => Float64List(n));
  for (var i = 0; i < n; i++) {
    kernel[i][i] = 1;
    for (var j = 0; j < i; j++) {
      kernel[i][j] = kernel[j][i] = matchKernel(features[i], features[j]);
    }
  }

  // Keep the same deterministic evaluation split as assistant/learn.py.
  // Always train on at least one example of every variant.
  final train = <int>[], test = <int>[], seen = <int>{};
  for (var i = 0; i < n; i++) {
    if (!seen.add(labels[i]) && test.length < n ~/ 5) {
      test.add(i);
    } else {
      train.add(i);
    }
  }
  var correct = 0, baseline = 0;
  if (test.isNotEmpty) {
    final weights = _fit(kernel, labels, classes, train);
    for (final row in test) {
      final scores = Float64List(classes);
      var nearest = train.first;
      for (final (i, example) in train.indexed) {
        final k = kernel[row][example];
        if (k > kernel[row][nearest]) nearest = example;
        for (var c = 0; c < classes; c++) {
          scores[c] += k * weights[i][c];
        }
      }
      if (scores.indexOf(scores.reduce(math.max)) == labels[row]) correct++;
      if (labels[nearest] == labels[row]) baseline++;
    }
  }
  return {
    'weights': _fit(kernel, labels, classes, List.generate(n, (i) => i)),
    'tested': test.length,
    'correct': correct,
    'baseline': baseline,
    'gpu': 'CPU',
  };
}

// Solve (K + 0.08 I) W = Y for all one-hot class targets at once. The
// regularized kernel is positive definite even for identical feature sets.
List<Float64List> _fit(
  List<Float64List> kernel,
  List<int> labels,
  int classes,
  List<int> rows,
) {
  final n = rows.length;
  final lower = List.generate(n, (i) => Float64List(i + 1));
  final weights = List.generate(n, (_) => Float64List(classes));
  for (var i = 0; i < n; i++) {
    // Cholesky factorization, then forward substitution.
    for (var j = 0; j <= i; j++) {
      var value = kernel[rows[i]][rows[j]];
      for (var k = 0; k < j; k++) {
        value -= lower[i][k] * lower[j][k];
      }
      lower[i][j] = i == j ? math.sqrt(value + .08) : value / lower[j][j];
    }
    for (var c = 0; c < classes; c++) {
      var value = labels[rows[i]] == c ? 1.0 : 0.0;
      for (var j = 0; j < i; j++) {
        value -= lower[i][j] * weights[j][c];
      }
      weights[i][c] = value / lower[i][i];
    }
  }
  // Back substitution through the transposed lower triangle.
  for (var i = n - 1; i >= 0; i--) {
    for (var c = 0; c < classes; c++) {
      var value = weights[i][c];
      for (var j = i + 1; j < n; j++) {
        value -= lower[j][i] * weights[j][c];
      }
      weights[i][c] = value / lower[i][i];
      if (!weights[i][c].isFinite) throw const FormatException('Invalid fit');
    }
  }
  return weights;
}
