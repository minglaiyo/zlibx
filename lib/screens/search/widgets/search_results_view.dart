import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:olib_api_plugin/olib_api_plugin.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../../models/display_book.dart';
import '../../../providers/external_search_notifier.dart';
import '../../../theme/app_layout.dart';
import '../../../widgets/book_card.dart';
import '../../../widgets/book_list_tile.dart';
import '../../../widgets/book_quick_actions_sheet.dart';
import '../../../widgets/loading_widget.dart';
import '../../../widgets/motion/motion.dart';
import 'article_tile.dart';
import 'fulltext_hit_tile.dart';


/// Search 结果区：结果数 / 页码 / 视图切换头 + 加载更多失败横幅 +
/// 四种结果列表（全文 / 文章 / 书本列表 / 书本网格）。
///
/// 从 search_screen 抽出（此前 1007 行编排页里约 260 行是这段展示
/// 逻辑）。三处视觉/动效升级：
/// 1. 网格↔列表切换由硬切改为 [MotionSwitch] 淡入淡出——
///    四个分支各自带互不相同的 Key，模式间切换同样有过渡；
/// 2. 每种结果条目接入一次性进场动画（[MotionEntrance]，前 8 条
///    错峰入场，滚动加载的新条目不再触发，尊重系统关闭动画设置）；
/// 3. 滚动加载监听从 ScrollController 换成交接页编排的
///    NotificationListener——AnimatedSwitcher 过渡期间新旧两个列表
///    同时在树上，一个 ScrollController 不能同时挂两个 ScrollPosition，
///    气泡通知则天然没有这个限制。
class SearchResultsView extends StatelessWidget {
  const SearchResultsView({
    super.key,
    required this.l10n,
    required this.resultCount,
    required this.currentPage,
    required this.totalPagesText,
    required this.isListView,
    required this.onToggleView,
    required this.onRetryLoadMore,
    required this.books,
    required this.hits,
    required this.articles,
    required this.onOpenBook,
    required this.onOpenFullTextHit,
    required this.onOpenArticle,
    this.error,
    this.isLoadingMore = false,
    this.isFullTextMode = false,
    this.isArticleMode = false,
    this.adaptiveGridColumns = false,
  });

  /// 外观设置里的"书籍网格自适应列数"（默认关），由 search_screen 读
  /// provider 后传进来；只影响书本网格那一支，列表 / 全文 / 文章分支不动。
  final bool adaptiveGridColumns;

  final AppLocalizations l10n;

  /// 当前分支的结果总数（fulltext=hits / article=articles / 其余=books）。
  final int resultCount;

  final int currentPage;

  /// 页码展示文本（外部源还有下一页时为 '…'）。
  final String totalPagesText;

  final bool isListView;

  /// 网格↔列表切换（仅书本分支展示按钮）。
  final VoidCallback onToggleView;

  /// 加载更多失败但已有结果时的错误文本；null 不显示横幅。
  final String? error;

  final bool isLoadingMore;

  final bool isFullTextMode;

  final bool isArticleMode;

  /// 书本分支的结果（外部源与 z站 通用搜索共用）。
  final List<DisplayBook> books;

  final List<FullTextHit> hits;

  final List<Article> articles;

  final ValueChanged<DisplayBook> onOpenBook;
  final ValueChanged<FullTextHit> onOpenFullTextHit;
  final ValueChanged<Article> onOpenArticle;

  /// 「重试」加载更多。
  final VoidCallback onRetryLoadMore;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _header(context),
        if (error != null) _loadMoreErrorBanner(context),
        Expanded(
          child: MotionSwitch(
            child: isFullTextMode
                ? _fullTextList(context)
                : isArticleMode
                ? _articleList(context)
                : isListView
                ? _bookList(context)
                : _bookGrid(context),
          ),
        ),
      ],
    );
  }

  Widget _header(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: cs.primaryContainer,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              l10n.searchResultsCount(resultCount),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: cs.onPrimaryContainer,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              l10n.searchPageProgress(currentPage, totalPagesText),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(
                context,
              ).textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant),
            ),
          ),
          // 文章/全文模式没有网格卡片，视图切换只对书本分支有意义。
          if (!isFullTextMode && !isArticleMode)
            IconButton(
              icon: Icon(
                isListView ? Icons.grid_view_rounded : Icons.view_list_rounded,
                color: cs.primary,
                size: 22,
              ),
              tooltip: isListView ? l10n.gridView : l10n.listView,
              onPressed: onToggleView,
            ),
        ],
      ),
    );
  }

  /// 加载更多失败但已有结果：横幅提示 + 重试（不清空已有结果）。
  Widget _loadMoreErrorBanner(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          Expanded(child: Text(l10n.searchMoreFailed)),
          TextButton(onPressed: onRetryLoadMore, child: Text(l10n.searchRetry)),
        ],
      ),
    );
  }

  Widget _fullTextList(BuildContext context) {
    return ListView.builder(
      key: const ValueKey('fulltext'),
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      itemCount: hits.length + (isLoadingMore ? 1 : 0),
      itemBuilder: (context, index) {
        if (index >= hits.length) {
          return const LoadingWidget.more();
        }
        final hit = hits[index];
        return MotionEntrance(
          index: index,
          child: FullTextHitTile(
            hit: hit,
            l10n: l10n,
            onTap: () => onOpenFullTextHit(hit),
          ),
        );
      },
    );
  }

  Widget _articleList(BuildContext context) {
    return ListView.builder(
      key: const ValueKey('article'),
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      itemCount: articles.length + (isLoadingMore ? 1 : 0),
      itemBuilder: (context, index) {
        if (index >= articles.length) {
          return const LoadingWidget.more();
        }
        final article = articles[index];
        return MotionEntrance(
          index: index,
          child: ArticleTile(
            article: article,
            l10n: l10n,
            onTap: () => onOpenArticle(article),
          ),
        );
      },
    );
  }

  Widget _bookList(BuildContext context) {
    return ListView.builder(
      key: const ValueKey('list'),
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      itemCount: books.length + (isLoadingMore ? 1 : 0),
      itemBuilder: (context, index) {
        if (index >= books.length) {
          return const LoadingWidget.more();
        }
        final book = books[index];
        return MotionEntrance(
          index: index,
          child: BookListTile(
            book: book,
            showCover: true,
            onTap: () => onOpenBook(book),
            // 长按封面：收藏 / 加入书单快捷面板（功能 2）。
            onLongPress: () => showBookQuickActionsSheet(context, book),
          ),
        );
      },
    );
  }

  Widget _bookGrid(BuildContext context) {
    // 外观设置里的"书籍网格自适应列数"（默认关）。关 = 原本那套按最大卡宽
    // 220 估列数的委托，逐像素不变；开 = 与首页 / 热门 / 最新上架 / 同类
    // 共用的那一个 [BookCard.adaptiveGridDelegate]。骨架网格
    // （search_skeleton_grid.dart）走同样的分支，两处必须一起改，否则加载
    // 完会看到列数跳一下。
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final effectiveAdaptive = AppLayout.useAdaptiveGrid(
          adaptiveGridColumns,
          width,
        );
        final gutter = effectiveAdaptive ? AppLayout.pageGutter(width) : 16.0;
        return GridView.builder(
          key: const ValueKey('grid'),
          padding: EdgeInsets.fromLTRB(gutter, 0, gutter, 16),
          gridDelegate: effectiveAdaptive
              ? BookCard.adaptiveGridDelegate(context, width)
              : const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 220,
                  childAspectRatio: 0.60,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,
                ),
          itemCount: books.length + (isLoadingMore ? 1 : 0),
          itemBuilder: (context, index) {
            if (index >= books.length) {
              return const LoadingWidget.more();
            }
            final book = books[index];
            // LibGen 搜索行不带封面（占位图标）：包一层懒加载壳,后台
            // 抓 ads.php 解析出封面 URL 后同参数重建卡片。
            if (book.source == BookSource.libgen &&
                (book.cover == null || book.cover!.isEmpty)) {
              return MotionEntrance(
                index: index,
                child: _LibgenLazyCoverCard(
                  book: book,
                  onTap: () => onOpenBook(book),
                  onLongPress: () => showBookQuickActionsSheet(context, book),
                ),
              );
            }
            return MotionEntrance(
              index: index,
              child: BookCard(
                book: book,
                searchResult: true,
                // 搜索结果同屏同 id 重复极罕见（不同 edition id 不同），
                // 可安全开 Hero。
                heroEnabled: true,
                onTap: () => onOpenBook(book),
                // 长按封面：收藏 / 加入书单快捷面板（功能 2）。
                onLongPress: () => showBookQuickActionsSheet(context, book),
              ),
            );
          },
        );
      },
    );
  }
}

/// LibGen 结果卡的封面懒加载壳：cover 为空时挂
/// [libgenListCoverProvider]（逐书抓 ads.php 解析,服务层按 md5 会话
/// 缓存 + 限流）,拿到 URL 后用同参数重建 [BookCard]；拿不到（无封面
/// / 镜像全挂）保持占位图,卡片其余行为不变。
class _LibgenLazyCoverCard extends ConsumerWidget {
  const _LibgenLazyCoverCard({
    required this.book,
    required this.onTap,
    required this.onLongPress,
  });

  final DisplayBook book;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final link = book.asLibgenBookData?.link ?? '';
    final coverAsync = link.isEmpty
        ? const AsyncValue<String?>.data(null)
        : ref.watch(libgenListCoverProvider(link));
    final cover = coverAsync.value;
    final display = (cover != null && cover.isNotEmpty)
        ? book.copyWithCover(cover)
        : book;
    return BookCard(
      book: display,
      searchResult: true,
      // 搜索结果同屏同 id 重复极罕见（不同 edition id 不同），
      // 可安全开 Hero。
      heroEnabled: true,
      onTap: onTap,
      onLongPress: onLongPress,
    );
  }
}
