// Booklists section of another user's profile page: header + rows,
// a loading row while the profile document loads, a short line when
// the user has none, an error row with a retry button, and the
// on-demand "load more" / per-page-retry tail rows. Pure parameters
// only — the paging state lives in ProfileBooklistsController, and
// the header count (null while not fully loaded) is computed once
// by the screen and passed in, so the header pill and this section
// title cannot drift apart.

import 'package:material_ui/material_ui.dart';
import 'package:olib_api_plugin/olib_api_plugin.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../../widgets/booklist_row.dart';
import '../../../widgets/loading_widget.dart';
import 'profile_widgets.dart';

/// The booklists section of another user's profile page.
class ProfileBooklistsSection extends StatelessWidget {
  final List<Booklist> booklists;
  final bool isLoading;
  final bool isPaging;
  final int? nextPage;
  final String? pageError;
  final String? error;

  /// Header count, computed once by the screen from the controller
  /// (null while the section is still loading / paging / failed /
  /// not fully loaded, or when there is no booklists section).
  final int? booklistCount;

  final VoidCallback onLoadMore;
  final VoidCallback onRetryPage;
  final VoidCallback onRetry;
  final ValueChanged<Booklist> onOpenBooklist;

  const ProfileBooklistsSection({
    super.key,
    required this.booklists,
    required this.isLoading,
    required this.isPaging,
    required this.nextPage,
    required this.pageError,
    required this.error,
    required this.booklistCount,
    required this.onLoadMore,
    required this.onRetryPage,
    required this.onRetry,
    required this.onOpenBooklist,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ProfileSectionHeader(title: l10n.booklists, count: booklistCount),
        if (isLoading)
          const LoadingWidget.more()
        else if (error != null)
          _BooklistsErrorRow(error: error!, onRetry: onRetry)
        else if (booklists.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: Text(
              l10n.noBooklists,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          )
        else ...[
          // 书单分组成一张圆角卡：行间细分隔线，与评论卡片同一套语言。
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: Material(
              color: Theme.of(context).colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(16),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  for (var i = 0; i < booklists.length; i++) ...[
                    if (i > 0) const Divider(height: 1, indent: 72),
                    BooklistRow(
                      list: booklists[i],
                      onTap: () => onOpenBooklist(booklists[i]),
                    ),
                  ],
                ],
              ),
            ),
          ),
          // 尾部三态（按需加载）：下一页加载中 → 细加载行；上一页拉
          // 失败 → 重试行（行留着，重拉同一页）；还可能有下一页 →
          // “加载更多”按钮；拉完了 → 什么都不加。
          if (isPaging)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: LoadingWidget.more(),
            )
          else if (pageError != null)
            _BooklistsPageErrorRow(
              pageError: pageError!,
              onRetryPage: onRetryPage,
            )
          else if (nextPage != null)
            _BooklistsLoadMoreRow(onLoadMore: onLoadMore),
        ],
      ],
    );
  }
}

/// "Load more" tail row: offers the next booklists page on demand.
/// Shown only when a further page may exist (the last fetched page
/// was full) and no page fetch is in flight or failed.
class _BooklistsLoadMoreRow extends StatelessWidget {
  final VoidCallback onLoadMore;

  const _BooklistsLoadMoreRow({required this.onLoadMore});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: Center(
        child: TextButton(
          onPressed: onLoadMore,
          child: Text(l10n.loadMore),
        ),
      ),
    );
  }
}

/// Per-page failure tail row: the loaded rows stay, and retry
/// re-requests the same page (the next page is untouched).
/// Same row language as the section error row below.
class _BooklistsPageErrorRow extends StatelessWidget {
  final String pageError;
  final VoidCallback onRetryPage;

  const _BooklistsPageErrorRow({
    required this.pageError,
    required this.onRetryPage,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      child: Row(
        children: [
          Icon(Icons.error_outline, size: 20, color: cs.error),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              pageError,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          TextButton(
            onPressed: onRetryPage,
            child: Text(l10n.retry),
          ),
        ],
      ),
    );
  }
}

/// Section error row: shown when both the fast path and the solver
/// failed to load page 1.
class _BooklistsErrorRow extends StatelessWidget {
  final String error;
  final VoidCallback onRetry;

  const _BooklistsErrorRow({required this.error, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      child: Row(
        children: [
          Icon(Icons.error_outline, size: 20, color: cs.error),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              error,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          TextButton(onPressed: onRetry, child: Text(l10n.retry)),
        ],
      ),
    );
  }
}
