// Manual reading status for downloaded books, ported from
// OpenlibExtended v1.9.0-beta1 (commit b064ab4). One entry per book
// in the library Hive box, key `readingStatus:<bookId>` (see
// storage_keys.dart) — the box is exported whole by backup, so the
// status rides along with backup/restore for free.
//
// Unread is the default and is stored as "no key": setting a book to
// unread deletes its key. Unknown stored values are ignored on load
// (treated as unread) instead of crashing the provider.
//
// The library box opens after the first frame (HiveService
// .initSecondary), so build() reads through libraryBoxOrNull and
// yields an empty map in the pre-open window; the downloads and
// detail screens are only reachable after startup, once the box is
// open. Writes go through libraryBoxAsync and update state only
// after the write lands — a failed write leaves the old status in
// place and the error propagates to the caller.
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/reading_status.dart';
import '../services/hive_service.dart';
import '../services/storage/storage_keys.dart';

class ReadingStatusNotifier extends Notifier<Map<String, ReadingStatus>> {
  @override
  Map<String, ReadingStatus> build() => _load();

  static Map<String, ReadingStatus> _load() {
    final box = HiveService.libraryBoxOrNull;
    if (box == null) return {};
    final out = <String, ReadingStatus>{};
    for (final key in box.keys) {
      if (key is! String || !key.startsWith(kReadingStatusPrefix)) continue;
      final status = ReadingStatus.fromKey(box.get(key) as String?);
      if (status != null && status != ReadingStatus.unread) {
        out[key.substring(kReadingStatusPrefix.length)] = status;
      }
    }
    return out;
  }

  ReadingStatus statusFor(String bookId) =>
      state[bookId] ?? ReadingStatus.unread;

  Future<void> setStatus(String bookId, ReadingStatus status) async {
    final key = readingStatusKeyFor(bookId);
    final box = await HiveService.libraryBoxAsync();
    if (status == ReadingStatus.unread) {
      await box.delete(key);
      state = Map.of(state)..remove(bookId);
    } else {
      await box.put(key, status.key);
      state = {...state, bookId: status};
    }
  }
}

final readingStatusProvider =
    NotifierProvider<ReadingStatusNotifier, Map<String, ReadingStatus>>(
      ReadingStatusNotifier.new,
    );
