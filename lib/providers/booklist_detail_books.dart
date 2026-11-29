// Book collection for one booklist detail controller (split out of
// booklist_detail_provider.dart): the three structures that must stay
// in sync — the ordered books, their id set, and the ids on the
// server-rendered first page — plus the two counters that reset with
// them. Only this class mutates them, so they cannot drift apart.
import 'package:olib_api_plugin/olib_api_plugin.dart';

/// The books of one booklist, with the invariants the controller
/// relies on: the id set is exactly the id set of the books, and the
/// first-page ids are a subset of it.
class BooklistDetailBookSet {
  final List<Book> _books = [];

  // O(1) membership checks while pages are appended.
  final Set<int> _bookIds = <int>{};

  // IDs currently represented by the server-rendered first page. On a
  // revalidation, this slice is replaced while page 2+ rows are kept.
  final Set<int> _firstPageIds = <int>{};

  /// 连续"整页无新增"计数（2026-11-21 修复）：上游无视 page 参数永远
  /// 回同一页时，去重后不增长——连续 2 页无新增就收口，别让加载行无
  /// 限转。loadFirst 清零。
  int noGrowthStreak = 0;

  /// papi 分页端点已确认缺席（本会话内）：后续页直接走 HTML 路由，
  /// 省一次注定 404 的请求。loadFirst 清零（换书单/换线路重探）。
  bool papiBroken = false;

  /// A copy of the books in display order, for painting into state.
  List<Book> get snapshot => List.of(_books);

  int get length => _books.length;

  int indexOfId(int id) => _books.indexWhere((book) => book.id == id);

  Book bookAt(int index) => _books[index];

  bool isFirstPageId(int id) => _firstPageIds.contains(id);

  void clear() {
    _books.clear();
    _bookIds.clear();
    _firstPageIds.clear();
    noGrowthStreak = 0;
    papiBroken = false;
  }

  /// Adds [book] unless its id is already present. Returns true when
  /// the book was added.
  bool add(Book book, {bool firstPage = false}) {
    if (!_bookIds.add(book.id)) return false;
    _books.add(book);
    if (firstPage) _firstPageIds.add(book.id);
    return true;
  }

  /// Inserts [book] at [index] unless its id is already present.
  /// Returns true when the book was inserted.
  bool insert(Book book, int index, {bool firstPage = false}) {
    if (!_bookIds.add(book.id)) return false;
    _books.insert(index.clamp(0, _books.length), book);
    if (firstPage) _firstPageIds.add(book.id);
    return true;
  }

  /// Removes the book at [index] from all three structures and
  /// returns it.
  Book removeAt(int index) {
    final removed = _books.removeAt(index);
    _bookIds.remove(removed.id);
    _firstPageIds.remove(removed.id);
    return removed;
  }

  /// Replaces the book at [index] in place. The replacement must
  /// carry the same id (the in-place note edit in saveNote); the id
  /// sets are untouched.
  void replaceAt(int index, Book book) {
    assert(
      book.id == _books[index].id,
      'replaceAt must keep the same book id',
    );
    _books[index] = book;
  }

  /// Merges [books] by id, skipping rows already present.
  void merge(List<Book> books) {
    for (final book in books) {
      add(book);
    }
  }

  /// Replaces the stale first-page rows with [books] while keeping
  /// the page-2+ rows already loaded (the pure collection part of
  /// the controller's _applyFirstPage; the state paint stays there).
  /// Clearing also resets the growth/papi counters, as before.
  void applyFirstPage(List<Book> books) {
    final laterPages = _books
        .where((book) => !_firstPageIds.contains(book.id))
        .toList();
    clear();
    for (final book in books) {
      add(book, firstPage: true);
    }
    merge(laterPages);
  }

  /// Debug-only invariant check for tests: the id set matches the
  /// book list exactly, and the first-page ids are a subset of it.
  /// Not @visibleForTesting: the controller calls this from its own
  /// debugInvariantsHold wrapper in production code, so the
  /// annotation would trip invalid_use_of_visible_for_testing_member.
  bool debugInvariantsHold() {
    if (_bookIds.length != _books.length) return false;
    for (final book in _books) {
      if (!_bookIds.contains(book.id)) return false;
    }
    return _bookIds.containsAll(_firstPageIds);
  }
}
