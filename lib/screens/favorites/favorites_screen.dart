import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:olib_api_plugin/olib_api_plugin.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../models/unified_shelf_item.dart';
import '../../providers/books_provider.dart';
import '../../providers/download_provider.dart';
import '../../providers/local_collection_provider.dart';
import '../../providers/shelf_categories_provider.dart';
import '../../providers/shelf_provider.dart';
import '../../routes/app_routes.dart';
import '../../screens/search/search_screen.dart';
import '../../theme/app_metrics.dart';
import '../../utils/app_snack.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/loading_widget.dart';
import 'category_actions.dart';
import 'shelf_export.dart';
import 'shelf_selection.dart';
import 'widgets/shelf_book_sliver.dart';
import 'widgets/shelf_chip.dart';
import 'widgets/single_book_actions.dart';


enum _ShelfSort { defaultOrder, title, author }

class FavoritesScreen extends ConsumerStatefulWidget {
  const FavoritesScreen({super.key});

  @override
  ConsumerState<FavoritesScreen> createState() => _FavoritesScreenState();
}

/// Orchestrator only: watches the shelf / categories providers, owns
/// the filters and the action wiring, and delegates the select mode
/// to [ShelfSelectionController], the category dialogs to
/// [ShelfCategoryActions] and the list / grid body to
/// [ShelfBookSliver].
class _FavoritesScreenState extends ConsumerState<FavoritesScreen>
    implements ShelfCategoryHost {
  final _searchController = TextEditingController();
  bool _isListView = false;
  String? _selectedCategoryId;
  _ShelfSort _sort = _ShelfSort.defaultOrder;

  /// Batch-selection state (see [ShelfSelectionController]); the
  /// screen listens and rebuilds when it changes.
  late final ShelfSelectionController _selection;

  /// The category flows (create / rename / delete / assign / manage),
  /// extracted to category_actions.dart.
  late final ShelfCategoryActions _actions = ShelfCategoryActions(this);

  @override
  void initState() {
    super.initState();
    _selection = ShelfSelectionController()..addListener(_onSelectionChanged);
  }

  void _onSelectionChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _selection.removeListener(_onSelectionChanged);
    _selection.dispose();
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final shelf = ref.watch(unifiedShelfProvider);
    final library = ref.watch(savedBooksProvider);
    final categories = ref.watch(shelfCategoriesProvider);
    final hasSourceError = _sourceError(library);

    final allItems = shelf.value ?? <UnifiedShelfItem>[];
    final visible = _filteredItems(allItems, categories);
    // Index built once per build so every item is an O(1) lookup
    // instead of a linear scan over all categories. Download state is
    // deliberately not read here: each tile watches
    // downloadTaskProvider for its own book id, so one progress tick
    // rebuilds only that tile instead of the whole shelf.
    final categoryNameById = <String, String>{
      for (final category in categories.categories) category.id: category.name,
    };
    // Only the select-mode app bar needs the visible library ids.
    final selectedVisible = _selection.isSelectMode
        ? visible
              .where((item) => item.source == ShelfSource.library)
              .map((item) => int.tryParse(item.rawBookId))
              .whereType<int>()
              .toSet()
        : const <int>{};

    return Scaffold(
      body: shelf is AsyncLoading && allItems.isEmpty
          ? LoadingWidget.page(message: l.loadingFavorites)
          : RefreshIndicator(
              onRefresh: () async {
                await ref.read(savedBooksProvider.notifier).loadSavedBooks();
              },
              child: CustomScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  _appBar(l, selectedVisible, allItems),
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                      child: Column(
                        children: [
                          if (!_selection.isSelectMode) _searchBar(l),
                          _categoryBar(l, allItems, categories),
                          _sortBar(l, visible.length),
                          if (hasSourceError) _errorBanner(l),
                        ],
                      ),
                    ),
                  ),
                  if (visible.isEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: _emptyState(l, hasSourceError),
                    )
                  else ...[
                    ShelfBookSliver(
                      items: visible,
                      categories: categories,
                      categoryNameById: categoryNameById,
                      isListView: _isListView,
                      isSelectMode: _selection.isSelectMode,
                      selectedBookIds: _selection.selectedBookIds,
                      onItemTap: _onItemTap,
                      onItemLongPress: _onItemLongPress,
                    ),
                    const SliverPadding(padding: EdgeInsets.only(bottom: 28)),
                  ],
                ],
              ),
            ),
      bottomNavigationBar:
          _selection.isSelectMode && _selection.selectedBookIds.isNotEmpty
          ? SelectionBottomBar(
              visible: visible,
              selectedBookIds: _selection.selectedBookIds,
              onAddToCategory: (items) => _actions.showCategoryPicker(items),
              onRemove: () => _confirmBatchRemove(l),
            )
          : null,
    );
  }

  List<UnifiedShelfItem> _filteredItems(
    List<UnifiedShelfItem> all,
    ShelfCategoriesState categories,
  ) {
    final query = _searchController.text.trim().toLowerCase();
    final result = all.where((item) {
      final assigned = categories.categoryFor(item);
      if (_selectedCategoryId == kShelfUncategorizedId && assigned != null) {
        return false;
      }
      if (_selectedCategoryId != null &&
          _selectedCategoryId != kShelfUncategorizedId &&
          assigned != _selectedCategoryId) {
        return false;
      }
      if (query.isEmpty) return true;
      return item.displayBook.title.toLowerCase().contains(query) ||
          (item.displayBook.author?.toLowerCase().contains(query) ?? false);
    }).toList();
    if (_sort != _ShelfSort.defaultOrder) {
      result.sort((a, b) {
        final left = _sort == _ShelfSort.title
            ? a.displayBook.title
            : a.displayBook.author ?? '';
        final right = _sort == _ShelfSort.title
            ? b.displayBook.title
            : b.displayBook.author ?? '';
        return left.toLowerCase().compareTo(right.toLowerCase());
      });
    }
    return result;
  }

  bool _sourceError(AsyncValue<dynamic> library) {
    return library.hasError;
  }

  Widget _appBar(
    AppLocalizations l,
    Set<int> visibleIds,
    List<UnifiedShelfItem> allItems,
  ) {
    if (_selection.isSelectMode) {
      return SliverAppBar(
        pinned: true,
        leading: IconButton(
          tooltip: l.cancel,
          icon: const Icon(Icons.close),
          onPressed: _selection.exit,
        ),
        title: Text('${_selection.selectedBookIds.length} ${l.shelfSelected}'),
        actions: [
          TextButton(
            onPressed: () => _selection.selectAllVisible(visibleIds),
            child: Text(l.selectAll),
          ),
        ],
      );
    }
    return SliverAppBar(
      pinned: true,
      floating: true,
      title: Text(l.shelfTitle),
      actions: [
        // #101：导出图书馆文本清单（一本书一行）。导出的是整个图书
        // 馆，不是当前筛选/搜索后的可见项。
        IconButton(
          tooltip: l.exportBookList,
          icon: const Icon(Icons.share_rounded),
          onPressed: allItems.isEmpty
              ? null
              : () => unawaited(exportShelf(context, allItems)),
        ),
        IconButton(
          tooltip: l.shelfManageCategories,
          icon: const Icon(Icons.label_outline_rounded),
          onPressed: _actions.manageCategories,
        ),
        IconButton(
          tooltip: _isListView ? l.shelfView : l.listView,
          onPressed: () => setState(() => _isListView = !_isListView),
          icon: Icon(
            _isListView ? Icons.grid_view_rounded : Icons.view_list_rounded,
          ),
        ),
      ],
    );
  }

  // 与首页搜索框一致：胶囊形 + 柔和投影，填充色/圆角沿用全局 inputDecorationTheme。
  Widget _searchBar(AppLocalizations l) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(30),
        boxShadow: AppShadows.elevated(Theme.of(context).brightness),
      ),
      child: TextField(
        controller: _searchController,
        onChanged: (_) {
          _selection.exit();
          setState(() {});
        },
        decoration: InputDecoration(
          hintText: l.shelfSearchHint,
          prefixIcon: const Icon(Icons.search_rounded),
          suffixIcon: _searchController.text.isEmpty
              ? null
              : IconButton(
                  tooltip: l.clear,
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () {
                    _searchController.clear();
                    setState(() {});
                  },
                ),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 20,
            vertical: 14,
          ),
        ),
      ),
    ),
  );

  Widget _categoryBar(
    AppLocalizations l,
    List<UnifiedShelfItem> all,
    ShelfCategoriesState state,
  ) {
    final scoped = all;
    return SizedBox(
      height: 44,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.zero,
        children: [
          _categoryChip(l.shelfAllCategories, null, scoped.length),
          _categoryChip(
            l.shelfUncategorized,
            kShelfUncategorizedId,
            scoped.where((item) => state.categoryFor(item) == null).length,
          ),
          for (final category in state.categories)
            _categoryChip(
              category.name,
              category.id,
              state.countFor(category.id, scoped),
            ),
          IconButton(
            tooltip: l.shelfNewCategory,
            visualDensity: VisualDensity.compact,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
            onPressed: _actions.createCategory,
            icon: const Icon(Icons.add_rounded, size: 20),
          ),
        ],
      ),
    );
  }

  Widget _categoryChip(String name, String? id, int count) => Padding(
    padding: const EdgeInsets.only(right: 6),
    child: Center(
      child: ShelfChip(
        label: '$name $count',
        selected: _selectedCategoryId == id,
        dense: true,
        onSelected: () {
          _selection.exit();
          setState(() => _selectedCategoryId = id);
        },
      ),
    ),
  );

  Widget _sortBar(AppLocalizations l, int count) => Padding(
    padding: const EdgeInsets.fromLTRB(2, 0, 0, 4),
    child: Row(
      children: [
        Expanded(
          child: Text(
            '${l.shelfCount(count)} · ${l.shelfLongPressHint}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        PopupMenuButton<_ShelfSort>(
          tooltip: l.shelfSort,
          onSelected: (value) => setState(() => _sort = value),
          itemBuilder: (_) => [
            PopupMenuItem(
              value: _ShelfSort.defaultOrder,
              child: Text(l.shelfSortDefault),
            ),
            PopupMenuItem(
              value: _ShelfSort.title,
              child: Text(l.shelfSortTitle),
            ),
            PopupMenuItem(
              value: _ShelfSort.author,
              child: Text(l.shelfSortAuthor),
            ),
          ],
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
            child: Row(
              children: [
                Icon(
                  Icons.swap_vert_rounded,
                  size: 18,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: 3),
                Text(
                  l.shelfSort,
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    ),
  );

  Widget _errorBanner(AppLocalizations l) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Card(
      child: ListTile(
        leading: const Icon(Icons.wifi_off_rounded),
        title: Text(l.shelfSourceLoadFailed),
        trailing: TextButton(
          onPressed: () {
            ref.read(savedBooksProvider.notifier).loadSavedBooks();
          },
          child: Text(l.retry),
        ),
      ),
    ),
  );

  Widget _emptyState(AppLocalizations l, bool hasSourceError) {
    final searched = _searchController.text.trim().isNotEmpty;
    final filtered = searched || _selectedCategoryId != null;
    final title = hasSourceError
        ? l.shelfSourceLoadFailed
        : filtered
        ? l.shelfNoMatches
        : l.shelfEmpty;
    final message = hasSourceError
        ? l.shelfRetryHint
        : filtered
        ? l.shelfTryOtherFilter
        : l.shelfEmptyMessage;
    return EmptyState(
      icon: filtered ? Icons.search_off_rounded : Icons.auto_stories_outlined,
      title: title,
      message: message,
      action: FilledButton.tonal(
        onPressed: hasSourceError
            ? () {
                ref.read(savedBooksProvider.notifier).loadSavedBooks();
              }
            : filtered
            ? () => setState(() {
                _searchController.clear();
                _selectedCategoryId = null;
              })
            : () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const SearchScreen()),
              ),
        child: Text(
          hasSourceError
              ? l.retry
              : filtered
              ? l.shelfClearFilters
              : l.shelfFindBooks,
        ),
      ),
    );
  }

  int? _libraryId(UnifiedShelfItem item) =>
      item.source == ShelfSource.library ? int.tryParse(item.rawBookId) : null;

  void _onItemTap(UnifiedShelfItem item) {
    final id = _libraryId(item);
    if (_selection.isSelectMode && id != null) {
      _selection.toggle(id);
      return;
    }
    if (_selection.isSelectMode) {
      // 本地收藏（外部源）没有站内数字 id，进不了选择模式；选择模式
      // 下点它不做任何事，避免误触。
      return;
    }
    final book = item.displayBook.original;
    if (book is Book) {
      AppRoutes.openBookDetailForBook(context, book);
    } else {
      // 本地收藏条目：DisplayBook 自带重建详情页所需的一切
      // （original 是还原出来的 BookData）。
      AppRoutes.openBookDetailForDisplayBook(context, item.displayBook);
    }
  }

  /// Long-press on a shelf row: library items enter select mode;
  /// non-library items (no library id) open the single-book sheet.
  void _onItemLongPress(UnifiedShelfItem item, DownloadTask? local) {
    final id = _libraryId(item);
    if (id == null) {
      _showSingleBookActions(item, local);
    } else {
      _selection.enter(id);
    }
  }

  /// Single-book sheet dispatch: the sheet (see
  /// [showSingleBookActions]) only returns the chosen action; the
  /// screen runs it — quick-open, category picker, local unsave,
  /// or detail.
  Future<void> _showSingleBookActions(
    UnifiedShelfItem item,
    DownloadTask? local,
  ) async {
    final action = await showSingleBookActions(context, item, local);
    if (!mounted) return;
    if (action == 'quick') {
      if (await quickOpenBook(
        ref,
        AppLocalizations.of(context)!,
        item,
        local,
        onMessage: (message) {
          if (mounted) _message(message);
        },
      )) {
        if (mounted) _onItemTap(item);
      }
    } else if (action == 'category') {
      await _actions.showCategoryPicker([item]);
    } else if (action == 'unsaveLocal') {
      await ref
          .read(localCollectionProvider.notifier)
          .remove(item.displayBook.source, item.displayBook.id);
      if (mounted) {
        _message(AppLocalizations.of(context)!.removedFromLocalCollection);
      }
    } else if (action == 'detail') {
      _onItemTap(item);
    }
  }

  void _confirmBatchRemove(AppLocalizations l) {
    final ids = _selection.selectedBookIds.map((id) => id.toString()).toList();
    confirmBatchRemove(
      context,
      l,
      ids,
      () => _selection.batchRemove(
        ids,
        (toRemove) =>
            ref.read(savedBooksProvider.notifier).unsaveBooks(toRemove),
      ),
    );
  }

  // ── ShelfCategoryHost: hooks for the extracted category flows ──

  @override
  AppLocalizations l10n() => AppLocalizations.of(context)!;

  @override
  void showMessage(String message) => _message(message);

  @override
  void onCategoryDeleted(String categoryId) {
    if (mounted && _selectedCategoryId == categoryId) {
      setState(() => _selectedCategoryId = null);
    }
  }

  void _message(String message) => showAppSnack(context, message);
}
