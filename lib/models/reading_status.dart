// Manual reading status for a downloaded book, ported from
// OpenlibExtended v1.9.0-beta1 (commit b064ab4): the user marks a
// book unread / in progress / completed by hand. zlibx has no
// reading progress — the in-app reader was reverted and the web
// reader's progress lives in browser localStorage, out of the app's
// reach — so the status is purely manual: no stored status means
// unread. Do not build progress tracking on top of this; lastReadTime
// stays untouched.

enum ReadingStatus {
  unread,
  inProgress,
  completed;

  // The stable key stored in Hive (`readingStatus:<bookId>`).
  String get key => name;

  // Parses a stored key; unknown, empty or null values are not a
  // status — the caller treats them as unread.
  static ReadingStatus? fromKey(String? key) {
    switch (key) {
      case 'unread':
        return ReadingStatus.unread;
      case 'inProgress':
        return ReadingStatus.inProgress;
      case 'completed':
        return ReadingStatus.completed;
      default:
        return null;
    }
  }
}
