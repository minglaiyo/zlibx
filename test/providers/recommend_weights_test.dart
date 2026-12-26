import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:zlibx/models/display_book.dart';
import 'package:zlibx/providers/recommend_weights.dart';

DisplayBook _book(String id) => DisplayBook(id: id, title: id, source: BookSource.zlibrary);

List<DisplayBook> _queue(String prefix, int n) =>
    [for (var i = 0; i < n; i++) _book('$prefix$i')];

void main() {
  group('mixWeighted', () {
    test('单路权重独占：只出该路', () {
      final out = mixWeighted(
        queues: [_queue('p', 10), _queue('r', 10), _queue('x', 10)],
        weights: [0, 0, 100],
        target: 5,
        random: Random(1),
      );
      expect(out.map((b) => b.id), ['x0', 'x1', 'x2', 'x3', 'x4']);
    });

    test('一路为空：份额让给其余两路，不白屏', () {
      final out = mixWeighted(
        queues: [_queue('p', 10), const [], _queue('x', 10)],
        weights: [50, 30, 20],
        target: 10,
        random: Random(2),
      );
      expect(out.length, 10);
      expect(out.every((b) => b.id.startsWith('p') || b.id.startsWith('x')),
          isTrue);
    });

    test('按 id 去重且不超 target', () {
      final out = mixWeighted(
        queues: [_queue('a', 10), _queue('a', 10), const []],
        weights: [50, 50, 0],
        target: 50,
        random: Random(3),
      );
      expect(out.length, 10);
      expect(out.map((b) => b.id).toSet().length, 10);
    });

    test('占比大致跟随权重', () {
      final out = mixWeighted(
        queues: [_queue('p', 500), _queue('r', 500), _queue('x', 500)],
        weights: [50, 30, 20],
        target: 300,
        random: Random(4),
      );
      final popular = out.where((b) => b.id.startsWith('p')).length;
      expect(popular, inInclusiveRange(120, 180));
    });
  });

  group('RecommendWeights', () {
    test('默认纯随机，预设数值正确', () {
      const weights = RecommendWeights();
      expect(weights.shares, [0, 0, 1]);
      expect(RecommendWeights.balanced.shares, [0.5, 0.3, 0.2]);
      expect(RecommendWeights.fresh.recent, 60);
      expect(RecommendWeights.wander.random, 60);
    });
  });
}
