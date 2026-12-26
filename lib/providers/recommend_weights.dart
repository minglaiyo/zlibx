import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/display_book.dart';
import '../services/hive_service.dart';

/// 推荐来源权重（2026-12-26）：热门 / 最新 / 随机主题词三路，
/// 各 0–100。随机推荐开关开时首页按权重加权混排；默认值
/// 0/0/100 = 现行纯随机，升级后观感不变，用户拖滑杆或点预设
/// 才开始混。某一路失败/为空时混排自动把它的份额让给其余路
/// （见 [mixWeighted]）。
class RecommendWeights {
  final int popular;
  final int recent;
  final int random;

  const RecommendWeights({
    this.popular = 0,
    this.recent = 0,
    this.random = 100,
  });

  static const balanced = RecommendWeights(popular: 50, recent: 30, random: 20);
  static const fresh = RecommendWeights(popular: 20, recent: 60, random: 20);
  static const wander = RecommendWeights(popular: 20, recent: 20, random: 60);

  int get total => popular + recent + random;

  /// 归一化占比（0–1），全 0 时各 0。
  List<double> get shares {
    if (total == 0) return const [0, 0, 0];
    return [popular / total, recent / total, random / total];
  }

  RecommendWeights copyWith({int? popular, int? recent, int? random}) =>
      RecommendWeights(
        popular: popular ?? this.popular,
        recent: recent ?? this.recent,
        random: random ?? this.random,
      );

  @override
  bool operator ==(Object other) =>
      other is RecommendWeights &&
      other.popular == popular &&
      other.recent == recent &&
      other.random == random;

  @override
  int get hashCode => Object.hash(popular, recent, random);
}

class RecommendWeightsNotifier extends Notifier<RecommendWeights> {
  @override
  RecommendWeights build() {
    int read(String key, int fallback) {
      final v = HiveService.settingsBox.get(key);
      return v is int ? v.clamp(0, 100) : fallback;
    }

    return RecommendWeights(
      popular: read('recommendWeightPopular', 0),
      recent: read('recommendWeightRecent', 0),
      random: read('recommendWeightRandom', 100),
    );
  }

  Future<void> set(RecommendWeights weights) async {
    // 三路全 0 禁止：至少留一路，否则首页无书可出。
    if (weights.total == 0) return;
    state = weights;
    final box = HiveService.settingsBox;
    await box.put('recommendWeightPopular', weights.popular);
    await box.put('recommendWeightRecent', weights.recent);
    await box.put('recommendWeightRandom', weights.random);
  }
}

final recommendWeightsProvider =
    NotifierProvider<RecommendWeightsNotifier, RecommendWeights>(
      RecommendWeightsNotifier.new,
    );

/// 按权重加权轮盘混排三路队列，取满 [target] 本、按 id 去重。
/// 权重为 0 或队列为空的路自动退出，其余路重新归一化——一路
/// 失败（队列传空）不白屏，份额让给其余两路。
List<DisplayBook> mixWeighted({
  required List<List<DisplayBook>> queues,
  required List<int> weights,
  required int target,
  Random? random,
}) {
  final rng = random ?? Random();
  final cursors = List<int>.filled(queues.length, 0);
  final seen = <String>{};
  final out = <DisplayBook>[];
  while (out.length < target) {
    var totalWeight = 0;
    for (var i = 0; i < queues.length; i++) {
      if (weights[i] > 0 && cursors[i] < queues[i].length) {
        totalWeight += weights[i];
      }
    }
    if (totalWeight == 0) break;
    var roll = rng.nextInt(totalWeight);
    var picked = -1;
    for (var i = 0; i < queues.length; i++) {
      if (weights[i] <= 0 || cursors[i] >= queues[i].length) continue;
      if (roll < weights[i]) {
        picked = i;
        break;
      }
      roll -= weights[i];
    }
    if (picked < 0) break;
    final book = queues[picked][cursors[picked]++];
    if (seen.add(book.id)) out.add(book);
  }
  return out;
}
