import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_warehouse/learning.dart';
import 'package:oyudent_warehouse/match_training.dart';
import 'package:oyudent_warehouse/receipt_draft.dart';
import 'package:oyudent_warehouse/stock.dart';

void main() {
  test(
    'CPU matcher solves the same regularized kernel as the GPU worker',
    () async {
      final model = await trainMatchesOnCpu(
        [
          {1, 2},
          {2, 3},
        ],
        [0, 1],
      );
      // The two normalized binary vectors have squared cosine similarity 1/4.
      const determinant = 1.08 * 1.08 - .25 * .25;
      final weights = model['weights'];
      expect(weights[0][0], closeTo(1.08 / determinant, 1e-10));
      expect(weights[0][1], closeTo(-.25 / determinant, 1e-10));
      expect(weights[1][0], closeTo(weights[0][1], 1e-10));
      expect(weights[1][1], closeTo(weights[0][0], 1e-10));
      expect(model['tested'], 0);
      expect(model['gpu'], 'CPU');
    },
  );

  test(
    'only repeat variants are held out, then all examples are fitted',
    () async {
      final model = await trainMatchesOnCpu(
        [
          {1},
          {2},
          {1},
          {3},
          {4},
          {5},
          {2},
          {6},
          {7},
          {8},
        ],
        [0, 1, 0, 2, 3, 4, 0, 5, 6, 7],
      );
      // Row 2 agrees with row 0. Row 6 has the features of a different class.
      expect(model['tested'], 2);
      expect(model['correct'], 1);
      expect(model['baseline'], 1);
      expect(model['weights'], hasLength(10));
      expect(model['weights'][2][0], closeTo(1 / 2.08, 1e-10));
      expect(model['weights'][6][0], greaterThan(0));
    },
  );

  test(
    'reviewed matches train without Python, restore and roll back',
    () async {
      final book = StockBook.demo();
      final first = book.variants.first, last = book.variants.last;
      final row = ReceiptRow()
        ..printedRef = 'EXT-91'
        ..description = 'Тусгай шаазан A1'
        ..ref = first.ref
        ..conflict = 'AI';
      final learner = MatchLearning()..enabled = true;
      expect(learner.collect([row], book), isFalse);
      row.confirmed = true;
      expect(learner.collect([row], book), isTrue);
      await learner.train(preferGpu: false);
      expect(learner.failed, isFalse);
      expect(learner.active!['gpu'], 'CPU');
      expect(learner.suggest(row, book), isNull);
      row.ref = last.ref;
      expect(learner.collect([row], book), isTrue);
      await learner.train(preferGpu: false);
      final restored = MatchLearning.fromJson(
        jsonDecode(jsonEncode(learner.toJson())),
      );
      row.ref = '';
      expect(restored.suggest(row, book), same(last));
      restored.rollback();
      expect(restored.suggest(row, book), same(first));
      expect(row.ref, isEmpty);
    },
  );

  test(
    'stopping or replacing a training job discards its late result',
    () async {
      final learner = MatchLearning()..enabled = true;
      learner.examples['resin'] = 'first';
      final old = learner.train(preferGpu: false);
      expect(learner.busy, isTrue);
      learner.examples['resin'] = 'second';
      await Future.wait([old, learner.train(preferGpu: false)]);
      expect(learner.active!['classes'], ['second']);
      expect(learner.previous, isNull);
      final existing = learner.active;
      final stopped = learner.train(preferGpu: false);
      learner.stop();
      await stopped;
      expect(learner.busy, isFalse);
      expect(learner.active, same(existing));
      expect(learner.previous, isNull);
    },
  );

  test('invalid saved training data leaves the active model intact', () async {
    final learner = MatchLearning()..enabled = true;
    learner.examples['resin'] = 'first';
    await learner.train(preferGpu: false);
    final existing = learner.active;
    for (var i = 0; i < 256; i++) {
      learner.examples['item $i'] = 'second';
    }
    await learner.train(preferGpu: false);
    expect(learner.failed, isTrue);
    expect(learner.active, same(existing));
    expect(learner.previous, isNull);
  });
}
