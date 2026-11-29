// Booklist detail arguments + state
// (split out of booklist_detail_provider.dart): the family key and
// the immutable state the controller paints.

import 'package:olib_api_plugin/olib_api_plugin.dart';

/// Arguments for BooklistDetailScreen. Equality is by list id and
/// URL so the screen's provider family resolves to the same
/// controller on rebuild, while a list whose page moved (or whose
/// count changed) gets a fresh controller. `canEdit` is deliberately
/// excluded: the screen reads it from its own widget arguments, not
/// from the controller, so it must not force a new controller.
class BooklistDetailArgs {
  final Booklist booklist;

  /// True only when the signed-in user owns this list (opened from the
  /// mine tab of the booklists screen). Only then is removing a book
  /// offered; other users' lists are read-only here.
  final bool canEdit;

  const BooklistDetailArgs({required this.booklist, this.canEdit = false});

  @override
  bool operator ==(Object other) =>
      other is BooklistDetailArgs &&
      other.booklist.id == booklist.id &&
      other.booklist.url == booklist.url;

  @override
  int get hashCode => Object.hash(booklist.id, booklist.url);
}

class BooklistDetailState {
  /// True only while there is no local snapshot to paint yet.
  final bool isLoading;
  final bool isLoadingMore;
  final String? error;

  /// Last next-page (load-more) failure, if any. Kept separate from
  /// [error] so one failed page doesn't error the whole list — the
  /// loaded books stay and retry re-requests the same page.
  final String? loadMoreError;
  final List<Book> books;
  final bool hasMore;
  final int nextPage;

  const BooklistDetailState({
    this.isLoading = true,
    this.isLoadingMore = false,
    this.error,
    this.loadMoreError,
    this.books = const [],
    this.hasMore = true,
    this.nextPage = 2,
  });

  BooklistDetailState copyWith({
    bool? isLoading,
    bool? isLoadingMore,
    String? error,
    bool clearError = false,
    String? loadMoreError,
    bool clearLoadMoreError = false,
    List<Book>? books,
    bool? hasMore,
    int? nextPage,
  }) {
    return BooklistDetailState(
      isLoading: isLoading ?? this.isLoading,
      isLoadingMore: isLoadingMore ?? this.isLoadingMore,
      error: clearError ? null : (error ?? this.error),
      loadMoreError: clearLoadMoreError
          ? null
          : (loadMoreError ?? this.loadMoreError),
      books: books ?? this.books,
      hasMore: hasMore ?? this.hasMore,
      nextPage: nextPage ?? this.nextPage,
    );
  }
}
