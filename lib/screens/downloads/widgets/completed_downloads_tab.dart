/// Completed tab of the downloads screen (P1-4 split of
/// local_downloads_screen.dart): the category filter bar + the
/// date-grouped list.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../../models/reading_status.dart';
import '../../../providers/reading_status_provider.dart';
import '../../../providers/shelf_categories_provider.dart';
import '../../../screens/favorites/category_actions.dart';
import '../../../screens/favorites/widgets/shelf_chip.dart';
import 'download_list.dart';

/// 已完成 Tab：分类筛选条 + 列表。任务 id 就是 bookId（历史条目按
/// bookId 存），分类归属用 `download:<bookId>` 键写进书架分类的
/// assignments 表。
class CompletedDownloadsTab extends ConsumerWidget {
  const CompletedDownloadsTab({
    super.key,
    required this.taskIds,
    required this.completedDates,
    required this.filter,
    required this.onFilterChanged,
    required this.statusFilter,
    required this.onStatusFilterChanged,
  });

  final List<String> taskIds;

  /// Download stamp per completed id (from the list structure):
  /// the list groups by date from this map.
  final Map<String, DateTime?> completedDates;
  final String? filter;
  final ValueChanged<String?> onFilterChanged;

  /// Manual reading-status filter (ported from OpenlibExtended
  /// b064ab4): null = all statuses, otherwise only books with that
  /// status; stacks with the category filter above.
  final ReadingStatus? statusFilter;
  final ValueChanged<ReadingStatus?> onStatusFilterChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context)!;
    final categories = ref.watch(shelfCategoriesProvider);
    final statuses = ref.watch(readingStatusProvider);
    ReadingStatus statusFor(String id) =>
        statuses[id] ?? ReadingStatus.unread;
    final visible = taskIds.where((id) {
      final assigned = categories.assignments['download:$id'];
      if (filter == kShelfUncategorizedId) {
        if (assigned != null) return false;
      } else if (filter != null) {
        if (assigned != filter) return false;
      }
      if (statusFilter != null && statusFor(id) != statusFilter) {
        return false;
      }
      return true;
    }).toList();

    return Column(
      children: [
        _CompletedCategoryBar(
          taskIds: taskIds,
          selected: filter,
          onSelected: onFilterChanged,
        ),
        _ReadingStatusFilterBar(
          taskIds: taskIds,
          selected: statusFilter,
          onSelected: onStatusFilterChanged,
        ),
        Expanded(
          child: DownloadList(
            taskIds: visible,
            groupDates: completedDates,
            emptyIcon: filter == null && statusFilter == null
                ? Icons.check_circle_outline_rounded
                : Icons.search_off_rounded,
            emptyTitle: filter == null && statusFilter == null
                ? l.noCompletedDownloads
                : l.shelfNoMatches,
            emptyMessage: filter == null && statusFilter == null
                ? l.downloadedBooksHere
                : l.shelfTryOtherFilter,
          ),
        ),
      ],
    );
  }
}

/// 阅读状态筛选 chips：全部 / 未读 / 在读 / 已读 + 计数，与分类
/// 筛选可叠加。未读 = 没有存状态的书（缺省即未读）。
class _ReadingStatusFilterBar extends ConsumerWidget {
  const _ReadingStatusFilterBar({
    required this.taskIds,
    required this.selected,
    required this.onSelected,
  });

  final List<String> taskIds;
  final ReadingStatus? selected;
  final ValueChanged<ReadingStatus?> onSelected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context)!;
    final statuses = ref.watch(readingStatusProvider);
    ReadingStatus statusFor(String id) =>
        statuses[id] ?? ReadingStatus.unread;
    final labels = <ReadingStatus?, String>{
      null: l.readingStatusAll,
      ReadingStatus.unread: l.statusUnread,
      ReadingStatus.inProgress: l.statusInProgress,
      ReadingStatus.completed: l.statusCompleted,
    };
    int countFor(ReadingStatus? status) => status == null
        ? taskIds.length
        : taskIds.where((id) => statusFor(id) == status).length;

    return SizedBox(
      height: 44,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 2, 16, 2),
        children: [
          for (final status in <ReadingStatus?>[
            null,
            ...ReadingStatus.values,
          ])
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Center(
                child: ShelfChip(
                  label: '${labels[status]} ${countFor(status)}',
                  selected: selected == status,
                  dense: true,
                  onSelected: () => onSelected(status),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 分类筛选 chips：全部 / 未分类 / 各分类 + 计数。分类的新建与改名
/// 仍在书架的「管理分类」里，这里只消费同一棵树。
class _CompletedCategoryBar extends ConsumerWidget {
  const _CompletedCategoryBar({
    required this.taskIds,
    required this.selected,
    required this.onSelected,
  });

  final List<String> taskIds;
  final String? selected;
  final ValueChanged<String?> onSelected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context)!;
    final categories = ref.watch(shelfCategoriesProvider);
    String? assignedFor(String id) => categories.assignments['download:$id'];

    return SizedBox(
      height: 44,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 2, 16, 2),
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: Center(
              child: ShelfChip(
                label: '${l.shelfAllCategories} ${taskIds.length}',
                selected: selected == null,
                dense: true,
                onSelected: () => onSelected(null),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: Center(
              child: ShelfChip(
                label:
                    '${l.shelfUncategorized} '
                    '${taskIds.where((id) => assignedFor(id) == null).length}',
                selected: selected == kShelfUncategorizedId,
                dense: true,
                onSelected: () => onSelected(kShelfUncategorizedId),
              ),
            ),
          ),
          for (final category in categories.categories)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Center(
                child: ShelfChip(
                  label:
                      '${category.name} '
                      '${taskIds.where((id) => assignedFor(id) == category.id).length}',
                  selected: selected == category.id,
                  dense: true,
                  onSelected: () => onSelected(category.id),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
