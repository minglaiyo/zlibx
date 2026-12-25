import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:olib_api_plugin/olib_api_plugin.dart';

import '../../constants/search_filters.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../models/display_book.dart';
import '../../providers/article_search_provider.dart';
import '../../providers/books_provider.dart';
import '../../providers/fulltext_search_provider.dart';
import '../../providers/search_filter_options_provider.dart';
import '../../providers/settings_provider.dart';
import '../../routes/app_routes.dart';
import '../../theme/app_metrics.dart';
import '../../utils/app_log.dart';
import '../../utils/app_snack.dart';
import 'barcode_scanner_screen.dart';
import 'recent_searches_store.dart';
import 'search_execution_controller.dart';
import 'search_filters.dart';
import 'widgets/search_body_view.dart';
import 'widgets/search_glass_header.dart';
import 'widgets/search_mode_selector.dart';

export 'search_screen_args.dart';

class SearchScreen extends ConsumerStatefulWidget {
  final BookSource? initialSource;

  /// Category to browse on open (empty query): set when the screen
  /// is opened from a book-detail category chip or the category
  /// picker. Null means a plain search screen.
  final int? initialCategoryId;
  final String? initialCategoryName;

  /// Query to pre-fill and run on open: set when the screen
  /// is opened from a book-detail author/publisher tap. Null means no
  /// preset query.
  final String? initialQuery;

  /// Field the [initialQuery] is scoped to (detail-page
  /// author/publisher tap). Null is an unscoped general search.
  final SearchField? initialField;

  const SearchScreen({
    super.key,
    this.initialSource,
    this.initialCategoryId,
    this.initialCategoryName,
    this.initialQuery,
    this.initialField,
  });

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

/// Orchestrator only: owns the query state (controller), the applied
/// filters ([SearchFilters]) and the recent-searches store, and wires
/// the presentation widgets (`widgets/search_glass_header.dart` 的
/// 头部、`widgets/search_body_view.dart` 的分支梯) together. 搜索只在
/// 用户按下搜索键时发起（[SearchBarField.onSubmitted]）；输入过程不发
/// 任何网络请求（曾经的实时 Google 搜索建议已于 2026-11-13 移除——
/// 按键即联网的行为与"按搜索键才搜"的预期冲突，慢链路上尤其打扰）。
///
/// 三个 ValueNotifier 把高频重建从整屏收窄到局部（审查 B2）：
///  * [_glassHeaderHeight]——头部布局期高度 → 结果区让位 padding；
///  * 滚动处理器——chips 列滚动折叠，折叠动画帧不再重挂整屏；
///  * [_isListView]——网格↔列表切换，只重建结果区。
/// 建议面板的逐字刷新由头部自己监听输入框（只重建头部一层）。
class _SearchScreenState extends ConsumerState<SearchScreen> {
  final _searchController = TextEditingController();

  /// 搜索建议（D1）的焦点态：面板只在输入框聚焦、查询非空且与上次
  /// 提交的不同（正在编写新查询）时出现；提交后随结果出现而收起。
  final _searchFocus = FocusNode();

  // z站通用搜索结果的 DisplayBook 缓存。此前 build 里每次
  // `searchState.books.map((b) => b.toDisplay()).toList()`——每个
  // setState（输入建议、视图切换、滚动加载计数）都重映射整页结果；
  // provider 每次数据变更都换新列表实例（[...books, ...] 或全新
  // 列表），所以按实例身份缓存即可，结果变更必然重算。
  List<Book>? _displaySourceBooks;
  List<DisplayBook> _displayBooks = const [];

  List<DisplayBook> _resolveDisplayBooks(List<Book> books) {
    if (!identical(books, _displaySourceBooks)) {
      _displaySourceBooks = books;
      _displayBooks = books.map((b) => b.toDisplay()).toList();
    }
    return _displayBooks;
  }

  // ── 毛玻璃遮罩头部(2026-11-20,与首页同款)──
  // 搜索框 + 建议面板 + chips 头部悬浮,结果从底下穿过;头部高度由
  // 头部的 _MeasureSize 在布局期实时上报(折叠/建议面板/键盘都会变),
  // 结果区的让位 padding 用 ValueListenableBuilder 跟随。
  final ValueNotifier<double> _glassHeaderHeight = ValueNotifier(68);

  // ── Filters (edited on the filter page, applied on 使用) ──
  final SearchFilters _filters = SearchFilters();

  /// 网格↔列表切换：ValueNotifier，切换只重建结果区（审查 B2）。
  final ValueNotifier<bool> _isListView = ValueNotifier(false);

  bool _isQueryEmpty = true;

  /// Recent-search keywords (Hive-backed, de-duped, capped at 12).
  final _recentSearches = RecentSearchesStore();

  /// Search execution + filter actions (see [SearchExecutionController]).
  late final SearchExecutionController _controller;

  @override
  void initState() {
    super.initState();
    _controller = SearchExecutionController(
      ref: ref,
      searchController: _searchController,
      filters: _filters,
      initialSource: widget.initialSource ?? BookSource.zlibrary,
      initialCategoryId: widget.initialCategoryId,
      initialCategoryName: widget.initialCategoryName,
      initialField: widget.initialField,
      onRememberSearch: _rememberSearch,
    )..addListener(_onExecutionChanged);
    _recentSearches.load();
    // Opened with a query (detail-page author/publisher tap): put
    // the query in the box before the listener is attached, so the
    // empty-state flag is set here rather than via a setState in
    // initState.
    final initialQuery = widget.initialQuery?.trim();
    if (initialQuery != null && initialQuery.isNotEmpty) {
      _searchController.text = initialQuery;
      _isQueryEmpty = false;
    }
    _searchController.addListener(_onQueryChanged);
    // Opened with a category (detail-page chip): browse it
    // immediately — an empty query plus a category is a browse, not
    // an empty page.
    if (_filters.categoryId != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _controller.runSearch(context);
      });
    }
    // Opened with a query: run it right after the first frame — the
    // query is already in the box, so the results come up directly.
    if (initialQuery != null && initialQuery.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _controller.performSearch(context);
      });
    }
  }

  void _onExecutionChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _searchController.removeListener(_onQueryChanged);
    _controller.removeListener(_onExecutionChanged);
    _controller.dispose();
    _searchController.dispose();
    _searchFocus.dispose();
    _glassHeaderHeight.dispose();
    _isListView.dispose();
    super.dispose();
  }

  // ── Query state ──────────────────────────────────────────────

  void _onQueryChanged() {
    // 只跟踪空/非空（决定空态视图与建议/历史区）；搜索本身只在按
    // 下搜索键时发起——输入过程不发任何网络请求。建议面板的逐字刷
    // 新在 SearchGlassHeader 内自管（它自己监听输入框，只重建头部
    // 一层），这里不再整屏 setState（审查 v2 P2）。
    final isEmpty = _searchController.text.trim().isEmpty;
    if (isEmpty != _isQueryEmpty) {
      setState(() => _isQueryEmpty = isEmpty);
    }
  }

  // ── Recent searches ──────────────────────────────────────────

  Future<void> _saveRecentSearches(List<String> searches) async {
    setState(() => _recentSearches.searches = searches);
    // 无痕模式（隐私锁配套）：内存态保留（本次会话 UI 照常），不落盘。
    if (ref.read(incognitoModeProvider)) return;
    try {
      await _recentSearches.persist();
    } catch (error) {
      AppLog.report(
        'Failed to save recent searches: ${error.runtimeType}',
        tag: 'search_screen',
      );
      if (mounted) {
        showAppSnack(
          context,
          AppLocalizations.of(context)!.searchHistorySaveFailed,
        );
      }
    }
  }

  void _rememberSearch(String query) {
    unawaited(_saveRecentSearches(_recentSearches.remembered(query)));
  }

  void _searchAgain(String keyword) {
    _searchController.text = keyword;
    _searchController.selection = TextSelection.collapsed(
      offset: keyword.length,
    );
    FocusScope.of(context).unfocus();
    _controller.performSearch(context);
  }

  void _removeRecentSearch(String keyword) {
    unawaited(_saveRecentSearches(_recentSearches.without(keyword)));
  }

  void _clearRecentSearches() {
    unawaited(_saveRecentSearches([]));
  }

  void _clearSearch() {
    _searchController.clear();
    _controller.clearSearchState();
    ref.read(searchProvider.notifier).reset();
    ref.read(fulltextSearchProvider.notifier).reset();
    ref.read(articleSearchProvider.notifier).reset();
    ref.read(externalSearchProvider.notifier).reset();
    // A picked category survives clearing the query: empty query
    // plus a category is a browse, so go back to browsing it (the
    // old category screen's clear-search did the same) — but only
    // in the z站 general search, where a category means anything.
    if (_filters.categoryId != null &&
        _controller.source == BookSource.zlibrary &&
        _controller.mode == SearchMode.general) {
      _controller.runSearch(context);
    }
  }

  /// 扫码搜书：打开全屏条码扫描页，扫到的 ISBN-13 直接作为查询词搜。
  /// An ISBN is an unscoped search: drop any author/publisher field
  /// scope from a previous tap-to-search before running it.
  Future<void> _openBarcodeScanner() async {
    final isbn = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const BarcodeScannerScreen()),
    );
    if (isbn == null || isbn.isEmpty || !mounted) return;
    _searchController.text = isbn;
    _controller.clearField();
    _controller.performSearch(context);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final locale = Localizations.localeOf(context).languageCode;
    // Plan item 6: the chips mirror the server-merged options when
    // available; while loading (or when the fetch failed) the
    // hardcoded tables are the UI.
    final filterOptions =
        ref.watch(searchFilterOptionsProvider).value ??
        SearchFilterOptions.local();
    final languageNames = languageDisplayNamesFor(
      filterOptions.languages,
      locale,
    );
    final orderNames = _controller.mode == SearchMode.fulltext
        ? getFulltextOrderDisplayNames(locale)
        : getOrderDisplayNames(locale);
    final extensionNames = extensionDisplayNamesFor(
      filterOptions.extensions,
      locale,
    );
    final isExternal = _controller.source != BookSource.zlibrary;
    // 外观设置里的"书籍网格自适应列数"（默认关）。结果网格和它的加载
    // 骨架共用同一个值。
    final adaptiveGrid = ref.watch(adaptiveGridProvider);

    final view = SearchViewState.resolve(
      ref,
      mode: _controller.mode,
      isExternal: isExternal,
      l10n: l10n,
      resolveDisplayBooks: _resolveDisplayBooks,
    );
    final isFullTextMode =
        _controller.mode == SearchMode.fulltext && !isExternal;
    final isArticleMode = _controller.mode == SearchMode.article && !isExternal;

    // Whether the results list is the branch on screen: the header
    // only folds away while results are shown. On the empty /
    // skeleton / error branches there is nothing to scroll, so the
    // header is forced visible there instead of getting stuck folded
    // away. SearchBodyView 用同一判定走分支，这里传下去。
    final showResults =
        !(_isQueryEmpty && _filters.categoryId == null) &&
        view.hasSearched &&
        !view.isLoading &&
        !view.loginRequired &&
        !(view.error != null && view.resultCount == 0) &&
        view.resultCount != 0;

    return Scaffold(
      body: SafeArea(
        top: true,
        bottom: false,
        // 2026-11-20:顶部改悬浮毛玻璃遮罩(与首页同款,blurEnabled
        // 门控)——结果区铺满全屏从头部底下穿过,滚动时搜索框/chips
        // 后面是实时模糊的结果流。
        child: Stack(
          children: [
            Positioned.fill(
              child: ValueListenableBuilder<double>(
                valueListenable: _glassHeaderHeight,
                builder: (context, headerHeight, child) => AnimatedPadding(
                  duration: AppMotion.standard,
                  padding: EdgeInsets.only(top: headerHeight),
                  child: child!,
                ),
                child: SearchBodyView(
                  l10n: l10n,
                  adaptiveGridColumns: adaptiveGrid,
                  isQueryEmpty: _isQueryEmpty,
                  categoryPicked: _filters.categoryId != null,
                  hasSearched: view.hasSearched,
                  isLoading: view.isLoading,
                  isLoadingMore: view.isLoadingMore,
                  loginRequired: view.loginRequired,
                  error: view.error,
                  resultCount: view.resultCount,
                  showResults: showResults,
                  isListViewListenable: _isListView,
                  onToggleView: () => _isListView.value = !_isListView.value,
                  onScrollNotification:
                      _controller.scrollHandler.onScrollNotification,
                  currentPage: view.currentPage,
                  totalPagesText: view.totalPagesText,
                  isFullTextMode: isFullTextMode,
                  isArticleMode: isArticleMode,
                  books: view.books,
                  hits: view.hits,
                  articles: view.articles,
                  recentSearches: _recentSearches.searches,
                  onSearchAgain: _searchAgain,
                  onRemoveRecentSearch: _removeRecentSearch,
                  onClearRecentSearches: _clearRecentSearches,
                  onOpenBook: (book) => _controller.openBook(context, book),
                  onOpenFullTextHit: (hit) =>
                      _controller.openFullTextHit(context, hit),
                  onOpenArticle: (article) =>
                      _controller.openArticle(context, article),
                  onRetryLoadMore: _controller.loadMore,
                  onRetrySearch: () => _controller.performSearch(context),
                  onOpenLogin: () => AppRoutes.openLogin(context),
                ),
              ),
            ),
            // 毛玻璃遮罩头部(与首页同款,blurEnabled 门控):搜索框 +
            // 建议面板 + chips;结果从它底下穿过,滚动时头部后面是实时
            // 模糊的结果流。头部高度/建议窗口/chips 折叠都在头部组件
            // 内部消化(见 SearchGlassHeader 文档)。
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: SearchGlassHeader(
                l10n: l10n,
                controller: _searchController,
                focusNode: _searchFocus,
                isExternal: isExternal,
                mode: _controller.mode,
                source: _controller.source,
                activeFilterCount: _filters.activeFilterCount(_controller.mode),
                isQueryEmpty: _isQueryEmpty,
                lastSubmittedQuery: _controller.lastSubmittedQuery,
                headerVisibleListenable:
                    _controller.scrollHandler.headerVisible,
                showResults: showResults,
                languageNames: languageNames,
                orderNames: orderNames,
                extensionNames: extensionNames,
                selectedLanguage: _filters.language,
                selectedOrder: _filters.order,
                selectedExtension: _filters.extension,
                selectedYearFrom: _filters.yearFrom,
                selectedYearTo: _filters.yearTo,
                exact: _filters.exactFor(_controller.mode),
                selectedCategoryName: _filters.categoryName,
                selectedContentType: _filters.contentType,
                onSubmitted: () => _controller.performSearch(context),
                onFilterTap: () =>
                    _controller.openFilterDialogForCurrentLocale(context),
                onClear: _clearSearch,
                onScanTap: _openBarcodeScanner,
                onSelectSuggestion: (text) {
                  _searchController.text = text;
                  _searchController.selection = TextSelection.collapsed(
                    offset: text.length,
                  );
                  _controller.performSearch(context);
                },
                onHeightChanged: (height) => _glassHeaderHeight.value = height,
                onSwitchSource: (source) =>
                    _controller.switchSource(context, source),
                onSwitchMode: (mode) => _controller.switchMode(context, mode),
                onResetLanguage: () => _controller.resetLanguageFilter(context),
                onResetOrder: () => _controller.resetOrderFilter(context),
                onResetExtension: () =>
                    _controller.resetExtensionFilter(context),
                onResetYearFrom: () => _controller.resetYearFromFilter(context),
                onResetYearTo: () => _controller.resetYearToFilter(context),
                onResetExact: () => _controller.resetExactFilter(context),
                onResetCategory: () => _controller.resetCategoryFilter(context),
                onResetContentType: () =>
                    _controller.resetContentTypeFilter(context),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
