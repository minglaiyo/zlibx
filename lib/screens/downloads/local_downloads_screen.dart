import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../providers/download_provider.dart';
import '../../utils/app_snack.dart';
import '../../utils/file_utils.dart';
import 'widgets/completed_downloads_tab.dart';
import 'widgets/download_list.dart';
import 'widgets/downloads_app_bar.dart';


class LocalDownloadsScreen extends ConsumerStatefulWidget {
  const LocalDownloadsScreen({super.key});

  @override
  ConsumerState<LocalDownloadsScreen> createState() =>
      _LocalDownloadsScreenState();
}

class _LocalDownloadsScreenState extends ConsumerState<LocalDownloadsScreen> {
  /// 已完成列表的分类筛选：null = 全部；`kShelfUncategorizedId` =
  /// 未分类；其余 = 分类 id。分类树与书架共用一份（方案 C1）。
  String? _completedFilter;

  /// Open the downloads folder (Download/zlibx); failure shows a snack.
  Future<void> _openFolder() async {
    final l = AppLocalizations.of(context)!;
    try {
      final opened = await openDownloadFolder();
      if (!opened && mounted) {
        showAppSnack(context, l.openFolderFailed);
      }
    } catch (error) {
      if (mounted) {
        showAppSnack(context, l.openFolderFailed);
      }
    }
  }

  /// Retry every failed task in one tap. Reuses each task's own source
  /// and direct link (same rationale as the per-row Retry button).
  void _retryFailed() {
    final l = AppLocalizations.of(context)!;
    final failed = ref.read(downloadProvider).where((t) => t.canRetry).toList();
    if (failed.isEmpty) {
      showAppSnack(context, l.noFailedDownloads);
      return;
    }
    for (final task in failed) {
      unawaited(
        ref.read(downloadProvider.notifier).startDownload(
              task.book,
              presetUrl: task.presetUrl,
              fallbackUrls: task.fallbackUrls,
              source: task.source,
              customSubfolder: task.customSubfolder,
            ),
      );
    }
    showAppSnack(context, l.retryStarted);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    // Structural watch only: the id lists (and so the tab counts and
    // order) change only when a task is added/removed, changes status,
    // or completes. Progress ticks do not rebuild this screen; each
    // row watches downloadTaskProvider for its own live task.
    final structure = ref.watch(downloadListStructureProvider);
    final ongoingIds = structure.ongoingIds;
    final completedIds = structure.completedIds;

    // How many tasks are in a retryable error state. A select() on the
    // count keeps progress ticks from rebuilding this screen.
    final retryCount = ref.watch(
      downloadProvider.select(
        (tasks) => tasks.where((t) => t.canRetry).length,
      ),
    );

    // No nested Scaffold: like the recommendation tab this page sits
    // under the home Scaffold (extendBody: true), so the lists can run
    // behind the floating nav. The header is a plain AppBar in a Column.
    final appBar = LocalDownloadsAppBar(
      title: l.downloads,
      openFolderTooltip: l.openFolder,
      ongoingLabel: '${l.ongoing} (${ongoingIds.length})',
      completedLabel: '${l.completed} (${completedIds.length})',
      accent: Theme.of(context).colorScheme.primary,
      onOpenFolder: _openFolder,
    );

    return DefaultTabController(
      length: 2,
      child: Material(
        color: Theme.of(context).scaffoldBackgroundColor,
        child: Column(
          children: [
            SizedBox(
              height:
                  appBar.preferredSize.height +
                  MediaQuery.paddingOf(context).top,
              child: appBar,
            ),
            Expanded(
              child: TabBarView(
                children: [
                  Column(
                    children: [
                      if (retryCount > 0)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                          child: SizedBox(
                            width: double.infinity,
                            child: FilledButton.tonalIcon(
                              onPressed: _retryFailed,
                              icon: const Icon(Icons.refresh_rounded, size: 18),
                              label: Text('${l.retryAllFailed} ($retryCount)'),
                            ),
                          ),
                        ),
                      Expanded(
                        child: DownloadList(
                          taskIds: ongoingIds,
                          emptyIcon: Icons.downloading_rounded,
                          emptyTitle: l.noActiveDownloads,
                          emptyMessage: l.downloadsAppearHere,
                        ),
                      ),
                    ],
                  ),
                  CompletedDownloadsTab(
                    taskIds: completedIds,
                    completedDates: structure.completedDates,
                    filter: _completedFilter,
                    onFilterChanged: (value) =>
                        setState(() => _completedFilter = value),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
