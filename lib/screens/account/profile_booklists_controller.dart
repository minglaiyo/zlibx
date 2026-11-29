// Booklists on one user's profile page: paging state machine +
// loading (cache-first SWR, page-1 fast path, per-page on-demand
// fetch). Split out of user_profile_screen.dart: the screen keeps
// the comments side and the build assembly; this controller owns
// every booklists field and load, and notifies listeners (the
// screen rebuilds on change, the same shape as
// CommentBookRefController) instead of calling setState.
//
// The challenge-solver fallback itself lives in
// ProfileChallengeSolver; this file only orchestrates it.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:olib_api_plugin/olib_api_plugin.dart';

import '../../services/booklist_html_cache.dart';
import '../../services/profile_challenge_solver.dart';

/// Booklists on one user's profile page. Constructed with the API,
/// the profile identity, and a way to read the current user at call
/// time (the screen passes `() => ref.read(authProvider).user`) —
/// never the Widget, never a setState.
class ProfileBooklistsController extends ChangeNotifier {
  ProfileBooklistsController({
    required ZLibraryApi api,
    required int userId,
    required String? userHash,
    required User? Function() currentUser,
  }) : _api = api,
       _userId = userId,
       _userHash = userHash,
       _currentUser = currentUser;

  final ZLibraryApi _api;
  final int _userId;
  final String? _userHash;
  final User? Function() _currentUser;

  List<Booklist> _booklists = [];
  bool _booklistsLoading = false;

  /// 下一页按需加载进行中（第 1 页已上屏，区块尾部的加载行靠它
  /// 显示；一次只拉一页）。
  bool _booklistsPaging = false;

  /// 下一次按需加载要拉的页码（null = 没有更多页：第 1 页或上一
  /// 次拉到的页不满 10 个、拉到空页，或已到 [_maxBooklistPages]
  /// 上限）。第 1 页满 10 个时置为 2，尾部“加载更多”提供它；拉到
  /// 一页后按是否满页推进，失败时保持不动（重试拉同一页）。
  int? _booklistsNextPage;

  /// 上一次按需拉页的错误（null = 无错误）：与 [_booklistsError]
  /// （第 1 页）分开，免得一页失败把整个区块打回错误态——已加载
  /// 的行留着，尾部只对这一页出重试行。
  String? _booklistsPageError;
  String? _booklistsError;

  /// 书单分页加载的代数：每次 [loadBooklists] 启动时递增，分页
  /// 循环的每次续接前校验——下拉刷新/重试叠上来时，旧加载在下一页
  /// 边界安静退场，不会把陈旧的行并进新列表。
  int _booklistsEpoch = 0;

  /// 分页循环的页数上限（防御值）：分页器给出真实页数，正常远小于
  /// 此值；一个 200 页（2000 个书单）的极端档案也只拉 200 个轻量
  /// HTML 文档。
  static const int _maxBooklistPages = 200;

  bool _disposed = false;

  List<Booklist> get booklists => _booklists;
  bool get isLoading => _booklistsLoading;
  bool get isPaging => _booklistsPaging;
  int? get nextPage => _booklistsNextPage;
  String? get pageError => _booklistsPageError;
  String? get error => _booklistsError;

  /// True once the section is settled: no load in flight, no page
  /// error, and no further page to fetch. The header pill and the
  /// section title share this through [booklistCount] so the two
  /// cannot drift apart.
  bool get isFullyLoaded =>
      !_booklistsLoading &&
      !_booklistsPaging &&
      _booklistsError == null &&
      _booklistsNextPage == null;

  /// 头部统计的书单数：无书单区（评论没带 hash）、加载中/分页中、
  /// 出错时，或还没拉完（[_booklistsNextPage] 非空，当前数只是已
  /// 加载的部分数）时返回 null，头部就不显示书单药丸（分页中显示
  /// 部分数会先报小再跳大，不如等齐了一次到位；按需加载下，不点
  /// “加载更多”就永远不知道总数，藏着比报小更诚实）。
  int? get booklistCount {
    final hash = _userHash;
    if (hash == null || hash.isEmpty) return null;
    if (!isFullyLoaded) return null;
    return _booklists.length;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  /// Paint the last-known booklists from the persistent cache, then
  /// refresh in the background (stale-while-revalidate). Without a
  /// cached page this is exactly the existing foreground load.
  Future<void> loadBooklistsCachedFirst() async {
    final hash = _userHash;
    if (hash == null || hash.isEmpty) return;
    if (_currentUser() == null) return;
    final url = _api.userProfilePageUrl(
      userId: _userId.toString(),
      userHash: hash,
    );
    final cachedHtml = await BooklistHtmlCache.get(url);
    if (cachedHtml != null &&
        !ProfileChallengeSolver.isChallengeHtml(cachedHtml)) {
      // Phase 3: parse through the Rust bridge when injected (await
      // before notifying — the parse is a Future under the hook).
      final lists = await parseUserProfileBooklistsH(
        cachedHtml,
        baseUrl: Uri.parse(url).origin,
      );
      if (_disposed) return;
      _booklists = lists;
      _booklistsLoading = false;
      _booklistsError = null;
      _notify();
      unawaited(loadBooklists(backgroundRefresh: true));
      return;
    }
    await loadBooklists();
  }

  /// The profile document's booklists tab, via the plugin. Page 1
  /// paints as soon as it lands; further pages are NOT auto-fetched
  /// (load-on-demand, issue #34: auto-fetching 71 pages at once is
  /// part of why the wall hits so often) — a full page 1 arms the
  /// tail "load more" row ([_booklistsNextPage] = 2), and each tap
  /// loads exactly one more page ([loadBooklistNextPage]). Skipped
  /// when the tapped comment carried no profile hash — the page then
  /// shows comments only. The profile page is an HTML route, so the
  /// mirror can wall Dio: on a browser-check error the WebView solver
  /// fetches the same page (the booklists screen's pattern). In
  /// background-refresh mode (cached rows on screen) the section
  /// keeps showing them: no loading row, and a failed refresh just
  /// leaves the cached rows in place.
  Future<void> loadBooklists({bool backgroundRefresh = false}) async {
    final hash = _userHash;
    if (hash == null || hash.isEmpty) return;
    if (_currentUser() == null) return;
    if (!backgroundRefresh) {
      _booklistsLoading = true;
      // 新一次加载把上一轮的分页加载行清掉：旧分页循环退出时不重置
      // 的话，这轮若只有 1 页就没人再碰这个旗标，卡尾的加载行会
      // 卡在屏上（epoch 守卫只保护数据，不保护 UI 旗标）。按需
      // 加载的下一页和页错误也一起清掉，免得旧的“加载更多”/重试
      // 行叠在新一轮第 1 页下面。
      _booklistsPaging = false;
      _booklistsNextPage = null;
      _booklistsPageError = null;
      _booklistsError = null;
      _notify();
    }
    final epoch = ++_booklistsEpoch;
    try {
      final response = await _api.getUserProfileBooklists(
        userId: _userId.toString(),
        userHash: hash,
      );
      if (_disposed || epoch != _booklistsEpoch) return;
      if (response.success && response.data != null) {
        _booklists = response.data!.lists;
        _booklistsLoading = false;
        _booklistsError = null;
        // 旧的页错误随新一轮第 1 页清掉（后台刷新不走上面的
        // 通知，也要清）。
        _booklistsPageError = null;
        // 第 1 页满 10 个才可能有第 2 页：不满一页就是最后一页，
        // 尾部不出“加载更多”。满 10 个也可能是正好 10 个，点
        // “加载更多”拉到空页时再收掉。
        _booklistsNextPage = response.data!.lists.length >= 10 ? 2 : null;
        _notify();
        return;
      }
      if (ProfileChallengeSolver.isChallengeError(response.error)) {
        final solved = await ProfileChallengeSolver.loadBooklistsViaSolver(
          api: _api,
          user: _currentUser(),
          url: _api.userProfilePageUrl(
            userId: _userId.toString(),
            userHash: hash,
          ),
          originalError: response.error ?? 'Failed to load booklists',
          isAlive: () => !_disposed,
          isCurrent: () => !_disposed && epoch == _booklistsEpoch,
          parse: parseUserProfileBooklistsH,
        );
        final lists = solved.lists;
        if (lists == null) {
          if (solved.error != null && !backgroundRefresh) {
            _booklistsLoading = false;
            _booklistsError = solved.error;
            _notify();
          }
          return;
        }
        _booklists = lists;
        _booklistsLoading = false;
        _booklistsError = null;
        _booklistsPageError = null;
        // 第 1 页满 10 个才可能有第 2 页（与上面相同的守卫）：
        // 按需加载，尾部“加载更多”提供它，不自动往下探。
        _booklistsNextPage = lists.length >= 10 ? 2 : null;
        _notify();
        return;
      }
      if (backgroundRefresh) return;
      _booklistsLoading = false;
      _booklistsError = response.error ?? 'Failed to load booklists';
      _notify();
    } catch (e) {
      if (_disposed || epoch != _booklistsEpoch) return;
      if (backgroundRefresh) return;
      _booklistsLoading = false;
      _booklistsError = e.toString();
      _notify();
    }
  }

  /// Load exactly one more booklists page on demand (the tail
  /// "load more" row calls this). Fetches [_booklistsNextPage] once
  /// and appends it; the tail then offers the following page, or
  /// closes when this page proves to be the last one.
  ///
  /// The loop does NOT stop at the page-1 total: the site's
  /// booklists paginator is a sliding window (page 1 shows 1–10, no
  /// Last link), so the total read off page 1 is only a lower bound
  /// (issue #34: a 71-page profile reads as 10 from page 1). A page
  /// is the last one when it is empty (past the end, e.g. the list
  /// shrank between fetches) or partial (< 10 lists), capped at
  /// [_maxBooklistPages]. The pages are NOT cached: the SWR cache
  /// only holds the profile document (page 1).
  ///
  /// A failed page does NOT wipe the section: the loaded rows stay
  /// and the tail shows a retry row for this same page
  /// ([_booklistsNextPage] is untouched, so retry re-requests it —
  /// the Mihon pattern: keep content, retry the same page). [epoch]
  /// is the generation captured at entry — a pull-refresh or retry
  /// that started later wins, and this load exits silently.
  Future<void> loadBooklistNextPage() async {
    final hash = _userHash;
    if (hash == null || hash.isEmpty) return;
    final nextPage = _booklistsNextPage;
    if (nextPage == null || _booklistsPaging) return;
    final epoch = _booklistsEpoch;
    _booklistsPaging = true;
    _booklistsPageError = null;
    _notify();
    try {
      final result = await _fetchBooklistPage(hash, nextPage, epoch);
      if (_disposed || epoch != _booklistsEpoch) return;
      if (result.error != null) {
        // 这一页拉不到（非墙失败，或解墙也失败）：保留已加载的行，
        // 尾部出重试行，下一页码不动，点重试就重拉这一页。
        _booklistsPaging = false;
        _booklistsPageError = result.error;
        _notify();
        return;
      }
      final fresh = result.lists ?? const <Booklist>[];
      if (fresh.isEmpty) {
        // 空页 = 已经过了最后一页，收掉“加载更多”。
        _booklistsPaging = false;
        _booklistsNextPage = null;
        _notify();
        return;
      }
      _booklistsPaging = false;
      // 按 id 去重：两页之间书单被增删时，分页可能整体位移，
      // 重复行宁缺勿双。
      final seen = _booklists.map((l) => l.id).toSet();
      _booklists = [
        ..._booklists,
        ...fresh.where((l) => !seen.contains(l.id)),
      ];
      // 不满一页（< 10 个）就是最后一页；满页则可能还有下一页
      // （上限 [_maxBooklistPages]）。
      _booklistsNextPage = fresh.length < 10 || nextPage >= _maxBooklistPages
          ? null
          : nextPage + 1;
      _notify();
    } on Object catch (e) {
      // 异常也只坏这一页：行留着，尾部出重试行。
      if (_disposed || epoch != _booklistsEpoch) return;
      _booklistsPaging = false;
      _booklistsPageError = e.toString();
      _notify();
    }
  }

  /// One paginated profile-booklists page (page ≥ 2): fast Dio first;
  /// on a browser-check wall, fall back to the WebView solver for
  /// that page (the booklist detail page's pattern). Returns the
  /// page's lists, an empty list when past the end, or an error when
  /// the page could not be loaded (a non-wall failure, or the solve
  /// failed — the caller shows it in the per-page retry row). A solve
  /// bridges the fresh wall cookies to Dio, so the next page tries
  /// Dio first again.
  Future<({List<Booklist>? lists, String? error})> _fetchBooklistPage(
    String hash,
    int page,
    int epoch,
  ) async {
    final response = await _api.getUserProfileBooklistsPage(
      userId: _userId.toString(),
      userHash: hash,
      page: page,
    );
    if (response.success && response.data != null) {
      return (lists: response.data!, error: null);
    }
    if (!ProfileChallengeSolver.isChallengeError(response.error)) {
      return (
        lists: null,
        error: response.error ?? 'Failed to load booklists',
      );
    }
    final solved = await ProfileChallengeSolver.fetchBooklistPageViaSolver(
      api: _api,
      user: _currentUser(),
      url: _api.userProfileBooklistsPageUrl(
        userId: _userId.toString(),
        userHash: hash,
        page: page,
      ),
      isCurrent: () => !_disposed && epoch == _booklistsEpoch,
      parse: parseUserProfileBooklistsH,
    );
    if (solved == null) {
      return (
        lists: null,
        error: response.error ?? 'Failed to load booklists',
      );
    }
    return (lists: solved, error: null);
  }
}
