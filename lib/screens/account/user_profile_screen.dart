import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:olib_api_plugin/olib_api_plugin.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../providers/auth_provider.dart';
import '../../providers/zlibrary_provider.dart';
import '../../routes/app_routes.dart';
import '../../utils/app_snack.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/gradient_app_bar.dart';
import '../../widgets/loading_widget.dart';
import '../../widgets/motion/motion.dart';
import '../comments/book_comments_screen.dart';
import 'booklist_detail_screen.dart';
import 'comment_book_ref_controller.dart';
import 'profile_booklists_controller.dart';
import 'widgets/profile_booklists_section.dart';
import 'widgets/profile_widgets.dart';


/// Another user's profile page, reached by tapping an avatar in a
/// comment row. Header (avatar + name from the tapped comment),
/// then that user's booklists and their posted comments (via
/// `getUserComments`, same endpoint order as "My Comments").
/// The booklists come from the profile document's server-rendered
/// booklists tab, which carries at most 10 lists — users with more
/// get the next page only when they ask for it ("load more" at the
/// tail; issue #11, issue #34): page 1 paints first, each further
/// page is fetched on demand from the paginated route
/// (`/profile/{id}/{hash}/booklists?page=N`) and appended. A failed
/// page keeps the loaded rows and offers a retry for that same page.
/// Their saved books are NOT shown: other users'
/// profiles have no library tab on the site, and `getUserSaved` reads
/// the session user only. The reading queue (`z-tab="plans"`) is NOT
/// shown either: its content was cut off in the capture and the app
/// has no reading-queue concept. Tapping a comment opens that book's
/// comments page; tapping its book-title row (cover thumbnail + title)
/// opens the book's detail page (the user-comments endpoint carries no
/// book hash, so it is resolved by a title search first — see
/// [_UserProfileScreenState._openBookDetail]); tapping a booklist
/// opens its detail page, with the carousel preview painting instantly.
class UserProfileScreen extends ConsumerStatefulWidget {
  final UserProfileArgs args;

  const UserProfileScreen({super.key, required this.args});

  @override
  ConsumerState<UserProfileScreen> createState() => _UserProfileScreenState();
}

class _UserProfileScreenState extends ConsumerState<UserProfileScreen> {
  List<UserCommentEntry> _entries = [];
  bool _isLoading = true;
  bool _loggedIn = true;

  /// 评论书名行的封面预取 + 跳详情（与我的评论页共用，见
  /// [CommentBookRefController]）。
  late final CommentBookRefController _bookRefController;

  /// 他人主页的书单区：分页状态与加载都在这里（见
  /// [ProfileBooklistsController]），屏侧只监听刷新。
  late final ProfileBooklistsController _booklistsController;

  UserProfileArgs get _args => widget.args;

  @override
  void initState() {
    super.initState();
    _bookRefController = CommentBookRefController(
      api: ref.read(zlibraryApiProvider),
    )..addListener(_onBookRefsChanged);
    _booklistsController =
        ProfileBooklistsController(
          api: ref.read(zlibraryApiProvider),
          userId: _args.userId,
          userHash: _args.userHash,
          currentUser: () => ref.read(authProvider).user,
        )..addListener(_onBooklistsChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _load();
      _booklistsController.loadBooklistsCachedFirst();
    });
  }

  void _onBookRefsChanged() {
    if (mounted) setState(() {});
  }

  void _onBooklistsChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _bookRefController.dispose();
    _booklistsController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (ref.read(authProvider).user == null) {
      setState(() {
        _loggedIn = false;
        _isLoading = false;
      });
      return;
    }
    setState(() => _isLoading = true);
    final api = ref.read(zlibraryApiProvider);
    final response = await api.getUserComments(_args.userId.toString());
    if (!mounted) return;
    setState(() {
      _entries = response.success && response.data != null
          ? response.data!.entries
          : const [];
      _isLoading = false;
    });
    unawaited(
      _bookRefController.prefetch(
        _entries.map((e) => (bookId: e.bookId, title: e.bookTitle)).toList(),
      ),
    );
  }

  void _showSnack(String message) {
    if (!mounted) return;
    showAppSnack(context, message);
  }

  /// 书名行 → 书籍详情：hash 反查、防重点与失败提示都在
  /// [CommentBookRefController]（与我的评论页共用），屏侧只负责导航。
  Future<void> _openBookDetail(UserCommentEntry entry) async {
    await _bookRefController.openBookDetail(
      bookId: entry.bookId,
      title: entry.bookTitle,
      onReady: (book) {
        if (!mounted) return;
        AppRoutes.openBookDetailForBook(context, book);
      },
      onFail: () => _showSnack(AppLocalizations.of(context)!.openBookFailed),
    );
  }

  /// Pull-to-refresh reloads both sections. The booklists load is
  /// not awaited here: it has its own loading state inside the
  /// section, and its solver fallback can take a while.
  Future<void> _refresh() async {
    unawaited(_booklistsController.loadBooklists());
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final args = _args;
    // 书单数只算一次，同时给头部药丸与书单区标题，两处不可能漂移。
    final booklistCount = _booklistsController.booklistCount;
    // 无书单区（评论没带 hash）时只显示评论。
    final hasBooklistsSection =
        args.userHash != null && args.userHash!.isNotEmpty;

    return Scaffold(
      appBar: GradientAppBar(title: args.userName),
      // loading → 登录态 → 内容：统一淡入淡出（此前硬切）。
      body: MotionSwitch(
        child: _isLoading
            ? LoadingWidget(
                key: const ValueKey('loading'),
                message: l10n.loading,
              )
            : !_loggedIn
            ? EmptyState(
                key: const ValueKey('login'),
                icon: Icons.login_rounded,
                title: l10n.loginToViewComments,
                action: FilledButton(
                  onPressed: () => AppRoutes.openLogin(context),
                  child: Text(l10n.login),
                ),
              )
            : RefreshIndicator(
                key: const ValueKey('content'),
                onRefresh: _refresh,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(0, 8, 0, 24),
                  children: [
                    ProfileHeader(
                      args: args,
                      commentCount: _entries.length,
                      booklistCount: booklistCount,
                    ),
                    if (hasBooklistsSection)
                      ProfileBooklistsSection(
                        booklists: _booklistsController.booklists,
                        isLoading: _booklistsController.isLoading,
                        isPaging: _booklistsController.isPaging,
                        nextPage: _booklistsController.nextPage,
                        pageError: _booklistsController.pageError,
                        error: _booklistsController.error,
                        booklistCount: booklistCount,
                        onLoadMore: () =>
                            _booklistsController.loadBooklistNextPage(),
                        onRetryPage: () =>
                            _booklistsController.loadBooklistNextPage(),
                        onRetry: () => _booklistsController.loadBooklists(),
                        onOpenBooklist: (list) =>
                            AppRoutes.openBooklistDetail(
                              context,
                              BooklistDetailArgs(booklist: list),
                            ),
                      ),
                    ProfileSectionHeader(
                      title: l10n.comments,
                      count: _entries.length,
                    ),
                    ..._commentCards(),
                  ],
                ),
              ),
      ),
    );
  }

  /// The comment cards, 12 px apart like "My Comments" — or a single
  /// short line when the user has posted none (a full empty state
  /// would hide the booklists above).
  List<Widget> _commentCards() {
    if (_entries.isEmpty) {
      final l10n = AppLocalizations.of(context)!;
      return [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
          child: Text(
            l10n.noComments,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ];
    }
    final args = _args;
    final cards = <Widget>[];
    for (var i = 0; i < _entries.length; i++) {
      final entry = _entries[i];
      if (i > 0) cards.add(const SizedBox(height: 12));
      cards.add(
        MotionEntrance(
          index: i,
          child: ProfileCommentCard(
            entry: entry,
            userName: args.userName,
            coverUrl: _bookRefController.refFor(entry.bookId)?.cover ?? '',
            isOpeningBook: _bookRefController.isOpening(entry.bookId),
            onCardTap: () => AppRoutes.openBookComments(
              context,
              BookCommentsArgs(
                bookId: entry.bookId,
                bookTitle: entry.bookTitle,
              ),
            ),
            onBookTap: () => _openBookDetail(entry),
          ),
        ),
      );
    }
    return cards;
  }
}
