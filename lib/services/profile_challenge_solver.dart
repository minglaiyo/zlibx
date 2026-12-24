// Challenge solving for one user's profile booklists page: the
// WebView solver fallback the profile screen uses when the mirror
// walls Dio (HTTP 503 browser-check page). Stateless helpers only —
// no page state lives here; the caller passes the URL, the current
// user (for the session install), liveness/epoch guards, and the
// parse callback, and applies the returned lists itself.
//
// This is the third copy of the "Dio -> wall -> solver -> bridge
// cookies -> parse -> finally clear session cookie" skeleton in the
// app (the other two live in booklists_controller.dart and
// booklist_detail_provider.dart). The three differ in endpoints,
// parsers, caches and failure handling, so they are deliberately
// NOT merged into one shared service here — this file moves the
// profile screen's copy verbatim.

import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:olib_api_plugin/olib_api_plugin.dart';

import 'booklist_html_cache.dart';
import 'challenge_html_cache.dart';
import 'wall_cookie_bridge.dart';
import 'webview_challenge_solver.dart';

/// Parses one solved profile-booklists document into its lists.
/// Matches [parseUserProfileBooklistsH].
typedef ProfileBooklistsParser =
    Future<List<Booklist>> Function(String html, {required String baseUrl});

/// Challenge solving for one user's profile booklists page. All
/// methods are static: no state is held between calls.
class ProfileChallengeSolver {
  ProfileChallengeSolver._();

  /// The plugin's short error for a browser-check wall
  /// ('HTTP 503: browser check page'), plus the older shapes a wall can
  /// surface as, so the solver fallback triggers on any of them.
  static bool isChallengeError(String? error) {
    if (error == null) return false;
    final lower = error.toLowerCase();
    return lower.contains('browser check') ||
        lower.contains('checking your browser') ||
        lower.contains('ddos-guard') ||
        lower.contains('cf_blocked') ||
        lower.contains('cf-challenge');
  }

  /// The solver only completes on real pages, but a cached page can be
  /// a stale challenge page — never parse one as an (empty) booklists
  /// page.
  static bool isChallengeHtml(String html) =>
      WebviewChallengeSolver.isChallengeHtml(html);

  /// Install the `remix_userid` / `remix_userkey` session into the
  /// WebView's CookieManager for the profile page's host (the reader's
  /// pattern — the manager is global on Android, so the solver's
  /// headless WebView sees them). Never put the keys in a URL.
  static Future<void> installSessionCookies(
    String userId,
    String userKey,
    String pageUrl,
  ) async {
    final uri = Uri.tryParse(pageUrl);
    if (uri == null || uri.host.isEmpty) return;
    final manager = CookieManager.instance();
    final url = WebUri('https://${uri.host}/');
    await manager.setCookie(
      url: url,
      name: 'remix_userid',
      value: userId,
      isSecure: true,
      isHttpOnly: true,
    );
    await manager.setCookie(
      url: url,
      name: 'remix_userkey',
      value: userKey,
      isSecure: true,
      isHttpOnly: true,
    );
  }

  /// One paginated profile-booklists page through the WebView
  /// challenge solver. Mirrors [loadBooklistsViaSolver] (install
  /// session, solve, bridge, parse, O8 cleanup) but for a single
  /// page and without caching — the app only re-reads the profile
  /// document (page 1) from cache, so caching page-N documents
  /// would just be dead data. Returns null when the solve failed
  /// or the page is still a challenge page.
  ///
  /// [isCurrent] is the caller's epoch guard (false once disposed or
  /// a newer load started); it is consulted at the same points the
  /// screen's `mounted` / epoch checks were.
  static Future<List<Booklist>?> fetchBooklistPageViaSolver({
    required ZLibraryApi api,
    required User? user,
    required String url,
    required bool Function() isCurrent,
    required ProfileBooklistsParser parse,
  }) async {
    final userKey = user?.remixUserkey;
    final hasSession = user != null && userKey != null && userKey.isNotEmpty;
    if (hasSession) {
      await installSessionCookies(user.id, userKey, url);
    }
    try {
      final html = await WebviewChallengeSolver.fetchHtmlAfterChallenge(url);
      if (!isCurrent()) return null;
      if (html == null || html.isEmpty || isChallengeHtml(html)) {
        return null;
      }
      // The solve earned wall-clearance cookies — hand them to Dio so
      // the next page tries the fast path first.
      await bridgeWallCookies(api, url);
      if (!isCurrent()) return null;
      return await parse(
        html,
        baseUrl: Uri.parse(url).origin,
      );
    } finally {
      // O8: the session only lives for this solve.
      if (hasSession) await deleteSessionCookies(pageUrl: url);
    }
  }

  /// Fetch the profile page through the WebView challenge solver and
  /// parse it with the parse callback. The session cookies go into
  /// the WebView's CookieManager first (the booklist detail screen's
  /// pattern). A failure here reports the fast path's original error,
  /// so the retry button re-runs the whole fast-then-solver
  /// sequence. On success the remaining pages load over Dio (the
  /// solve just cleared the wall cookies — see [bridgeWallCookies] —
  /// so they take the fast path).
  ///
  /// Returns the parsed lists on success. On a failed solve (or a
  /// page that is still a challenge page) returns
  /// `(lists: null, error: originalError)`; on an aborted solve
  /// (disposed, or a newer load started) returns
  /// `(lists: null, error: null)` and the caller changes nothing.
  /// The solved page goes into the persistent cache so the next open
  /// paints it instantly.
  ///
  /// [isAlive] is the caller's disposed check (the screen's
  /// `mounted`); [isCurrent] is the epoch guard (disposed or a newer
  /// load started). Both are consulted at the same points the
  /// screen's checks were — note the post-bridge check is
  /// [isAlive] only, exactly as the screen had it.
  static Future<({List<Booklist>? lists, String? error})>
  loadBooklistsViaSolver({
    required ZLibraryApi api,
    required User? user,
    required String url,
    required String originalError,
    required bool Function() isAlive,
    required bool Function() isCurrent,
    required ProfileBooklistsParser parse,
  }) async {
    // When this fetch started, for the invalidation check on the
    // store below (see BooklistHtmlCache).
    final fetchedAt = DateTime.now();
    final userKey = user?.remixUserkey;
    final hasSession = user != null && userKey != null && userKey.isNotEmpty;
    if (hasSession) {
      await installSessionCookies(user.id, userKey, url);
    }
    try {
      var html = ChallengeHtmlCache.get(url);
      if (html != null && isChallengeHtml(html)) {
        // A stale challenge page must not short-circuit the solve.
        html = null;
      }
      html ??= await WebviewChallengeSolver.fetchHtmlAfterChallenge(url);
      if (!isCurrent()) return (lists: null, error: null);
      if (html == null || html.isEmpty || isChallengeHtml(html)) {
        return (lists: null, error: originalError);
      }
      // `html` is a mutable local, so its null-check promotion does
      // not survive past this point — pin it to a final first.
      final pageHtml = html;
      // The solve earned wall-clearance cookies — hand them to Dio so
      // the next HTML load skips the solver. The solved page also goes
      // into the persistent cache so the next open paints it instantly.
      await bridgeWallCookies(api, url);
      if (!isAlive()) return (lists: null, error: null);
      BooklistHtmlCache.store(url, pageHtml, fetchedAt: fetchedAt);
      final lists = await parse(
        pageHtml,
        baseUrl: Uri.parse(url).origin,
      );
      if (!isCurrent()) return (lists: null, error: null);
      return (lists: lists, error: null);
    } finally {
      // O8: the session only lives for this solve (see BooklistSolver).
      if (hasSession) await deleteSessionCookies(pageUrl: url);
    }
  }
}
