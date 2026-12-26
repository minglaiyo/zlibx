// 首页推荐的独立设置区块。随机推荐是内容/推荐行为，不是外观，
// 所以单独占一个区块（SectionHeader + 单开关卡片），不塞进外观
// 底部弹层——外观弹层只留主题/模糊/导航条/布局这类观感开关。
// 随机开关开时下方展开推荐权重（2026-12-26，用户定 v2 样式：
// 白色圆角卡片、每路一行滑杆、占比条、三档预设胶囊）。
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../../providers/recommend_weights.dart';
import '../../../providers/settings_provider.dart';
import 'section_header.dart';
import 'settings_card.dart';

class RecommendationSection extends ConsumerWidget {
  const RecommendationSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final randomRecommend = ref.watch(randomRecommendProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 20),
        SectionHeader(icon: Icons.shuffle_rounded, title: t.recommended),
        SettingsCard(
          child: SwitchListTile(
            title: Text(t.recommendationRandom),
            subtitle: Text(
              t.recommendationRandomDesc,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            value: randomRecommend,
            activeThumbColor: cs.primary,
            contentPadding: const EdgeInsets.symmetric(horizontal: 16),
            onChanged: (value) {
              ref.read(randomRecommendProvider.notifier).setEnabled(value);
            },
          ),
        ),
        if (randomRecommend) const _WeightsCard(),
      ],
    );
  }
}

class _WeightsCard extends ConsumerWidget {
  const _WeightsCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final weights = ref.watch(recommendWeightsProvider);
    final shares = weights.shares;
    final names = [t.popularBooks, t.recentlyAdded, t.recommendWeightRandom];
    final values = [weights.popular, weights.recent, weights.random];
    final barColors = [
      cs.primary,
      cs.primary.withValues(alpha: 0.55),
      cs.primary.withValues(alpha: 0.25),
    ];

    void setLane(int lane, double value) {
      final v = value.round();
      final next = switch (lane) {
        0 => weights.copyWith(popular: v),
        1 => weights.copyWith(recent: v),
        _ => weights.copyWith(random: v),
      };
      if (next.total == 0) return;
      ref.read(recommendWeightsProvider.notifier).set(next);
    }

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: SettingsCard(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              t.recommendWeights,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            Text(
              t.recommendWeightsDesc,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: cs.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            for (var lane = 0; lane < 3; lane++) ...[
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(names[lane]),
                  Text(
                    '${values[lane]} · ${(shares[lane] * 100).round()}%',
                    style: TextStyle(color: cs.onSurfaceVariant),
                  ),
                ],
              ),
              Slider(
                value: values[lane].toDouble(),
                max: 100,
                divisions: 20,
                onChanged: (value) => setLane(lane, value),
              ),
            ],
            const SizedBox(height: 4),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: Row(
                children: [
                  for (var lane = 0; lane < 3; lane++)
                    Expanded(
                      flex: (shares[lane] * 1000).round(),
                      child: Container(height: 8, color: barColors[lane]),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Text(
              [
                for (var lane = 0; lane < 3; lane++)
                  '${names[lane]} ${(shares[lane] * 100).round()}%',
              ].join(' · '),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: cs.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                for (final (label, preset) in [
                  (t.recommendWeightBalanced, RecommendWeights.balanced),
                  (t.recommendWeightFresh, RecommendWeights.fresh),
                  (t.recommendWeightWander, RecommendWeights.wander),
                ]) ...[
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => ref
                          .read(recommendWeightsProvider.notifier)
                          .set(preset),
                      style: OutlinedButton.styleFrom(
                        shape: const StadiumBorder(),
                        backgroundColor: weights == preset
                            ? cs.primaryContainer
                            : null,
                      ),
                      child: Text(label),
                    ),
                  ),
                  if (preset != RecommendWeights.wander)
                    const SizedBox(width: 8),
                ],
              ],
            ),
            const SizedBox(height: 12),
            Text(
              t.recommendWeightsFallback,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: cs.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
