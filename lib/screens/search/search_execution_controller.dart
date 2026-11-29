// Search execution + filter actions for the search screen: the
// four-way search dispatch, source/mode switching, load-more, open
// navigation, and the filter-change hub with its reset methods and
// filter-dialog assembly. Split out of search_screen.dart (the
// screen keeps the query box, the recent searches, the barcode
// scanner and the build assembly).
//
// The filter cluster lives here rather than in a second file on
// purpose: it touches exactly the same shared state as the
// execution cluster ([filters], [mode], the search box text,
// [lastSubmittedQuery], the [applyFilterChange] hub and the ref) —
// a separate class would re-thread all of that as constructor
// params and callbacks for no decoupling gain. [applyFilterChange]
// stays the single hub: every reset, the dialog return, and the
// category reset re-run the search through it.
//
// The controller is a [ChangeNotifier]: the screen listens and
// rebuilds, the same shape as the other screen-local controllers
// (it never calls setState and never holds a BuildContext —
// methods that need one take it as a parameter, and every call site
// is mounted-checked exactly as the screen did before the split).
// It owns the source / mode / field scope / last submitted query
// and the [scrollHandler]; the text controller and the
// [SearchFilters] instance are created by the screen and handed in
// (the filters file documents screen ownership of the instance).

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:olib_api_plugin/olib_api_plugin.dart';

import '../../constants/search_filters.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../models/display_book.dart';
import '../../providers/article_search_provider.dart';
import '../../providers/auth_provider.dart';
import '../../providers/books_provider.dart';
import '../../providers/fulltext_search_provider.dart';
import '../../providers/search_filter_options_provider.dart';
import '../../providers/update_provider.dart';
import '../../routes/app_routes.dart';
import '../../utils/isbn.dart';
import '../../widgets/update_dialog.dart';
import '../reader/reader_screen.dart';
import 'search_filters.dart';
import 'search_scroll_handler.dart';
import 'widgets/search_filter_dialog.dart';
import 'widgets/search_mode_selector.dart';

/// Search execution for one search screen: runs searches, switches
/// source/mode, loads more pages, opens books/articles, and applies
/// filter changes. Constructed with the screen's [WidgetRef], its
/// text controller and its [SearchFilters] instance, plus the
/// opening preset (source / category / field scope) and a callback
/// that records a submitted query in the recent searches.
class SearchExecutionController extends ChangeNotifier {
  SearchExecutionController({
    required WidgetRef ref,
    required TextEditingController searchController,
    required SearchFilters filters,
    required BookSource initialSource,
    required int? initialCategoryId,
    required String? initialCategoryName,
    required SearchField? initialField,
    required void Function(String query) onRememberSearch,
  })  : _ref = ref,
        searchController = searchController,
        filters = filters,
        _source = initialSource,
        _field = initialField,
        _onRememberSearch = onRememberSearch {
    filters.categoryId = initialCategoryId;
    filters.categoryName = initialCategoryName;
    scrollHandler = SearchScrollHandler(onLoadMore: loadMore);
  }

  final WidgetRef _ref;

  /// The screen's query box. The controller only reads its text;
  /// the screen owns (and disposes) it.
  final TextEditingController searchController;

  /// The screen's filter state (same instance the screen reads in
  /// build). Mutated here by the resets, the mode switch and the
  /// dialog return.
  final SearchFilters filters;

  /// Scroll-driven header fold + load-more (see [SearchScrollHandler]).
  late final SearchScrollHandler scrollHandler;

  BookSource _source;

  /// z站 search mode: 通用 / 文章 / 全文检索. The full-text-only
  /// extras (words/phrase match + exact flag) live in [SearchFilters];
  /// their default is `words` / off (the site's working default,
  /// device-proven 2026-11-11). The order default differs per mode
  /// ('popular' for full-text, 'default' for general and article
  /// search) — see [switchMode].
  SearchMode _mode = SearchMode.general;

  /// Field the current query is scoped to (detail-page author/
  /// publisher tap). Null = unscoped general search. Cleared on
  /// clear / source switch / mode switch, the same way the category
  /// scope is.
  SearchField? _field;

  String _lastSubmittedQuery = '';

  final void Function(String query) _onRememberSearch;

  bool _disposed = false;

  BookSource get source => _source;
  SearchMode get mode => _mode;
  SearchField? get field => _field;
  String get lastSubmittedQuery => _lastSubmittedQuery;

  /// Clears the author/publisher field scope (barcode scan and
  /// clear-search do this; an ISBN is an unscoped search).
  void clearField() {
    if (_disposed) return;
    _field = null;
    notifyListeners();
  }

  /// Clears the submitted-query state on clear-search: the last
  /// submitted query and the field scope both go, so the header
  /// stops showing a stale submitted query.
  void clearSearchState() {
    if (_disposed) return;
    _lastSubmittedQuery = '';
    _field = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    scrollHandler.dispose();
    super.dispose();
  }

  // ── Filter handling ──────────────────────────────────────────

  /// A filter change re-runs the current query immediately so the
  /// result set always reflects the visible filter chips. Re-runs
  /// only when there is something to run: a submitted query, or a
  /// picked category (empty query plus a category is a browse).
  void applyFilterChange(BuildContext context) {
    if (_disposed) return;
    notifyListeners();
    final query = searchController.text.trim();
    final canRun = query.isEmpty
        ? filters.categoryId != null
        : query == _lastSubmittedQuery;
    if (canRun) performSearch(context);
  }

  void resetLanguageFilter(BuildContext context) {
    if (_disposed) return;
    filters.language = 'all';
    applyFilterChange(context);
  }

  void resetOrderFilter(BuildContext context) {
    if (_disposed) return;
    filters.order = _mode == SearchMode.fulltext ? 'popular' : 'default';
    applyFilterChange(context);
  }

  void resetExtensionFilter(BuildContext context) {
    if (_disposed) return;
    filters.extension = 'all';
    applyFilterChange(context);
  }

  void resetYearFromFilter(BuildContext context) {
    if (_disposed) return;
    filters.yearFrom = null;
    applyFilterChange(context);
  }

  void resetYearToFilter(BuildContext context) {
    if (_disposed) return;
    filters.yearTo = null;
    applyFilterChange(context);
  }

  void resetExactFilter(BuildContext context) {
    if (_disposed) return;
    if (_mode == SearchMode.fulltext) {
      filters.fullTextExact = false;
    } else {
      filters.generalExact = false;
    }
    applyFilterChange(context);
  }

  /// Clear the category scope (and the content type, which only
  /// exists inside a category). With an empty query the stale
  /// category results are dropped too, so the empty-query view shows
  /// again; with a submitted query the search re-runs unscoped.
  void resetCategoryFilter(BuildContext context) {
    if (_disposed) return;
    filters.categoryId = null;
    filters.categoryName = null;
    filters.contentType = null;
    if (searchController.text.trim().isEmpty) {
      _ref.read(searchProvider.notifier).reset();
    }
    applyFilterChange(context);
  }

  void resetContentTypeFilter(BuildContext context) {
    if (_disposed) return;
    filters.contentType = null;
    applyFilterChange(context);
  }

  /// The filter button in the search bar: opens the filter dialog
  /// with the current locale's display names (same maps the chips
  /// mirror). Article mode passes empty language / extension maps —
  /// their rows hide (the request carries none of those filters).
  /// The dialog stages edits and only returns them when 使用 is
  /// tapped; closing discards.
  ///
  /// Plan item 6: the name maps come from the server-merged options
  /// when available; while loading (or when the fetch failed) the
  /// hardcoded tables are the UI.
  void openFilterDialogForCurrentLocale(BuildContext context) {
    if (_disposed) return;
    final locale = Localizations.localeOf(context).languageCode;
    final filterOptions =
        _ref.read(searchFilterOptionsProvider).valueOrNull ??
        SearchFilterOptions.local();
    // 文章模式（v2）与全文一样带语言/格式筛选：`/s/` 表单的筛选参数
    // 名已站点验证（languages[]/extensions[]），不再隐藏这两行。
    unawaited(
      openFilterDialog(
        context,
        languageDisplayNamesFor(filterOptions.languages, locale),
        _mode == SearchMode.fulltext
            ? getFulltextOrderDisplayNames(locale)
            : getOrderDisplayNames(locale),
        extensionDisplayNamesFor(filterOptions.extensions, locale),
      ),
    );
  }

  Future<void> openFilterDialog(
    BuildContext context,
    Map<String, String> languageNames,
    Map<String, String> orderNames,
    Map<String, String> extensionNames,
  ) async {
    if (_disposed) return;
    final l10n = AppLocalizations.of(context)!;
    final result = await showDialog<SearchFilterResult>(
      context: context,
      builder: (context) => SearchFilterDialog(
        mode: _mode,
        language: filters.language,
        order: filters.order,
        extension: filters.extension,
        yearFrom: filters.yearFrom,
        yearTo: filters.yearTo,
        exact: filters.exactFor(_mode),
        matchType: filters.fullTextMatchType,
        contentType: filters.contentType,
        categoryId: filters.categoryId,
        categoryName: filters.categoryName,
        languageNames: languageNames,
        orderNames: orderNames,
        extensionNames: extensionNames,
        contentTypeNames: {
          'book': l10n.contentTypeBook,
          'article': l10n.contentTypeArticle,
        },
        defaultOrder: _mode == SearchMode.fulltext ? 'popular' : 'default',
        showCategory:
            _source == BookSource.zlibrary && _mode == SearchMode.general,
      ),
    );
    if (result == null || _disposed) return;
    filters.applyFrom(result, mode: _mode);
    applyFilterChange(context);
  }

  // ── Search execution ─────────────────────────────────────────

  void performSearch(BuildContext context) {
    if (_disposed) return;
    final query = searchController.text.trim();
    // An empty query is a browse, not a no-op, when a category is
    // picked — but it is never remembered as a recent search, and it
    // only browses in the z站 general search (a category means
    // nothing on another source or mode).
    final canBrowseCategory =
        filters.categoryId != null &&
        _source == BookSource.zlibrary &&
        _mode == SearchMode.general;
    if (query.isEmpty && !canBrowseCategory) return;
    _lastSubmittedQuery = query;
    notifyListeners();
    if (runSearch(context) && query.isNotEmpty) _onRememberSearch(query);
  }

  bool runSearch(BuildContext context) {
    if (_disposed) return false;
    if (_ref.read(updateProvider).isBlocked) {
      unawaited(showUpdateDialog(context));
      return false;
    }

    // A fresh search reloads the results from the top, so a
    // scroll-folded header comes back with them (and the
    // accumulated scroll direction starts over). ValueNotifier 写入
    // 即可——值相同不通知，头部自己收。
    scrollHandler.reset();

    // Plan item 7: a whole query that is a bare ISBN (typed or pasted,
    // with or without separators) searches its canonical ISBN-13
    // digits; anything else goes out unchanged. The box keeps the
    // user's text — only the request is normalised.
    final query = normalizeIsbnQuery(searchController.text.trim());
    // Plan item 6: the API values come from the server-merged options
    // when available; while loading (or when the fetch failed) the
    // hardcoded tables are the request.
    final filterOptions =
        _ref.read(searchFilterOptionsProvider).valueOrNull ??
        SearchFilterOptions.local();
    final languageApiValues = filterOptions.languageApiValues;
    final extensionApiValues = filterOptions.extensions;
    if (_source != BookSource.zlibrary) {
      _ref
          .read(externalSearchProvider.notifier)
          .search(query, _source, field: _field);
      return true;
    }

    if (_mode == SearchMode.fulltext) {
      _ref
          .read(fulltextSearchProvider.notifier)
          .search(
            FullTextSearchParams(
              query: query,
              type: filters.fullTextMatchType,
              exact: filters.fullTextExact,
              yearFrom: filters.yearFrom,
              yearTo: filters.yearTo,
              languages: languageApiValues[filters.language] != null
                  ? [languageApiValues[filters.language]!]
                  : null,
              extensions: extensionApiValues[filters.extension] != null
                  ? [extensionApiValues[filters.extension]!]
                  : null,
              order: filters.order,
            ),
          );
      return true;
    }

    if (_mode == SearchMode.article) {
      _ref
          .read(articleSearchProvider.notifier)
          .search(
            ArticleSearchParams(
              query: query,
              order: searchOrders[filters.order],
              exact: filters.generalExact,
              yearFrom: filters.yearFrom,
              yearTo: filters.yearTo,
              languages: languageApiValues[filters.language] != null
                  ? [languageApiValues[filters.language]!]
                  : null,
              extensions: extensionApiValues[filters.extension] != null
                  ? [extensionApiValues[filters.extension]!]
                  : null,
            ),
          );
      return true;
    }

    // A picked category scopes the general search to the category
    // HTML routes (browse when the query is empty, in-category
    // search otherwise) with the same filters the old category
    // screen passed; without one it is the plain eapi search.
    if (filters.categoryId != null) {
      _ref
          .read(searchProvider.notifier)
          .search(
            SearchParams(
              query: query,
              yearFrom: filters.yearFrom,
              yearTo: filters.yearTo,
              languages: languageApiValues[filters.language] != null
                  ? [languageApiValues[filters.language]!]
                  : null,
              extensions: extensionApiValues[filters.extension] != null
                  ? [extensionApiValues[filters.extension]!]
                  : null,
              order: searchOrders[filters.order],
              exact: filters.generalExact,
              categoryId: filters.categoryId,
              contentTypes: filters.contentType == null
                  ? null
                  : [filters.contentType!],
            ),
          );
      return true;
    }

    _ref
        .read(searchProvider.notifier)
        .search(
          SearchParams(
            query: query,
            yearFrom: filters.yearFrom,
            yearTo: filters.yearTo,
            languages: languageApiValues[filters.language] != null
                ? [languageApiValues[filters.language]!]
                : null,
            extensions: extensionApiValues[filters.extension] != null
                ? [extensionApiValues[filters.extension]!]
                : null,
            order: searchOrders[filters.order],
            exact: filters.generalExact,
            // Field scope from a detail-page author/publisher tap:
            // the eapi search has no server-side field parameter, so
            // the provider filters the returned books client-side.
            field: _field,
          ),
        );
    return true;
  }

  void switchSource(BuildContext context, BookSource source) {
    if (_disposed) return;
    if (source == _source) return;
    _source = source;
    _lastSubmittedQuery = '';
    _field = null;
    notifyListeners();
    _ref.read(searchProvider.notifier).reset();
    _ref.read(fulltextSearchProvider.notifier).reset();
    _ref.read(articleSearchProvider.notifier).reset();
    _ref.read(externalSearchProvider.notifier).reset();
    if (searchController.text.trim().isNotEmpty) {
      performSearch(context);
    } else if (filters.categoryId != null && source == BookSource.zlibrary) {
      // Back to z站 with a category picked: browse it again (the
      // reset above dropped the results).
      runSearch(context);
    }
  }

  /// Switch between the z站 search modes (通用 / 文章 / 全文检索). The
  /// sort selection resets to the new mode's default ('popular' for
  /// full-text, 'default' for general and article) so a sort value
  /// from one mode can never leak into the other endpoint's request.
  /// The category scope clears with it — a category belongs to the
  /// general search, the way its sort default does.
  void switchMode(BuildContext context, SearchMode mode) {
    if (_disposed) return;
    if (mode == _mode) return;
    _mode = mode;
    filters.order = mode == SearchMode.fulltext ? 'popular' : 'default';
    filters.categoryId = null;
    filters.categoryName = null;
    filters.contentType = null;
    _lastSubmittedQuery = '';
    _field = null;
    notifyListeners();
    _ref.read(searchProvider.notifier).reset();
    _ref.read(fulltextSearchProvider.notifier).reset();
    _ref.read(articleSearchProvider.notifier).reset();
    if (searchController.text.trim().isNotEmpty) performSearch(context);
  }

  /// 结果列表滚到距底部 200px 内时加载下一页。四个源的分发此前在
  /// _onScroll 与重试按钮里各写了一份，收口到这里。
  void loadMore() {
    if (_disposed) return;
    if (_source != BookSource.zlibrary) {
      _ref.read(externalSearchProvider.notifier).loadMore();
    } else if (_mode == SearchMode.fulltext) {
      _ref.read(fulltextSearchProvider.notifier).loadMore();
    } else if (_mode == SearchMode.article) {
      _ref.read(articleSearchProvider.notifier).loadMore();
    } else {
      _ref.read(searchProvider.notifier).loadMore();
    }
  }

  void openBook(BuildContext context, DisplayBook book) {
    if (_disposed) return;
    // A removed book from a category list keeps its download blocked
    // on the detail page (the category pages carry the per-card
    // unavailability; plain search results have none).
    final zBook = book.asZLibBook;
    final unavailableReason = zBook == null
        ? null
        : _ref.read(searchProvider).unavailableReasons[zBook.id];
    AppRoutes.openBookDetailForDisplayBook(
      context,
      book,
      unavailableReason: unavailableReason,
    );
  }

  void openFullTextHit(BuildContext context, FullTextHit hit) {
    if (_disposed) return;
    AppRoutes.openBookDetailForDisplayBook(
      context,
      hit.book.toDisplay(),
      unavailableReason: hit.unavailableReason,
    );
  }

  /// Opens one article's site detail page in the reader WebView —
  /// the same session-installed page the online reader uses. Articles
  /// have no eapi detail flow (those endpoints are book-only), so the
  /// site's own page (which carries the download button) is the v1
  /// interaction. The URL host is the API line's own domain — the
  /// same host the session was already issued for — so the session
  /// rides along whenever the user is signed in. Removed articles
  /// still open (site behaviour: the page stays reachable).
  void openArticle(BuildContext context, Article article) {
    if (_disposed) return;
    final url = article.url;
    if (url == null || url.isEmpty) return;
    final user = _ref.read(authProvider).user;
    AppRoutes.openReader(
      context,
      ReaderArgs(
        url: url,
        title: article.title,
        remixUserId: user?.id,
        remixUserKey: user?.remixUserkey,
      ),
    );
  }
}
