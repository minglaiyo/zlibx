// Downloads provider. The models live in download_task.dart, the tab
// structure in download_list_structure.dart, and the notifier's larger
// method clusters in the part files below. Dart cannot split one class
// body across parts, so each part declares a private mixin applied to
// DownloadNotifier; the public API stays on the notifier itself.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:olib_api_plugin/olib_api_plugin.dart';
import 'package:path_provider/path_provider.dart';

import '../l10n/generated/app_localizations.dart';
import '../l10n/locale_resolution.dart';
import '../models/display_book.dart';
import '../services/download_foreground_service.dart';
import '../services/download_stall_guard.dart';
import '../services/download_target.dart';
import '../services/error_report/error_report_models.dart';
import '../services/error_report/error_reporter.dart';
import '../services/hive_service.dart';
import '../services/http_client.dart';
import '../services/media_store.dart';
import '../services/pending_uri_writer.dart';
import '../services/resumable_downloader.dart';
import '../services/storage_service.dart';
import '../services/web_service.dart';
import '../utils/app_log.dart';
import '../utils/diagnostics.dart';
import '../utils/file_utils.dart';
import '../utils/json_utils.dart';
import 'download_slot_pool.dart';
import 'download_task.dart';
import 'saved_books_notifier.dart';
import 'settings_provider.dart';
import 'zlibrary_provider.dart';

export 'download_task.dart';
export 'download_list_structure.dart';

part 'download_paths.dart';
part 'download_engine.dart';
part 'download_history.dart';

/// Aggregate foreground-notification text for the active downloads.
/// [loc] is resolved by the caller (the notification has no
/// BuildContext); the text used to be hardcoded Chinese
/// (review 2026-12-11).
({int count, int percent, String text}) downloadNotificationSummary(
  Iterable<DownloadTask> tasks,
  AppLocalizations loc,
) {
  final active = tasks
      .where(
        (task) =>
            task.status == DownloadStatus.downloading ||
            task.status == DownloadStatus.pending,
      )
      .toList();
  if (active.isEmpty) {
    return (count: 0, percent: 0, text: loc.downloadNotificationIdle);
  }
  final percent =
      (active.fold<double>(0, (sum, task) => sum + task.progress) /
              active.length *
              100)
          .round();
  final text = active.length == 1
      ? loc.downloadNotificationProgress(percent)
      : loc.downloadNotificationProgressMulti(active.length, percent);
  return (count: active.length, percent: percent, text: text);
}

/// Shared state and small helpers for the DownloadNotifier mixins below.
/// `ref` is deliberately not cached in a `late final` field: ref.invalidate
/// re-runs build() on the same notifier instance.
abstract class _DownloadNotifierBase extends Notifier<List<DownloadTask>> {
  // Getters, not `late final` fields: ref.invalidate (account switch,
  // line change, logout) re-runs build() on the SAME notifier instance,
  // and a second assignment to a late final throws LateInitializationError
  // — the same trap that blanked the library screen in SavedBooksNotifier.
  ZLibraryApi get _api => ref.read(zlibraryApiProvider);
  StorageService get _storage => ref.read(storageServiceProvider);
  final Map<String, CancelToken> _cancelTokens = {};

  @visibleForTesting
  int get liveCancelTokenCount => _cancelTokens.length;

  /// Which ids hold a live cancel token. Tests assert on this rather
  /// than the bare count: two cancelling paths that race can transiently
  /// drop the count below any expected mid-test value, and only the ids
  /// tell which round actually kept its token.
  @visibleForTesting
  Set<String> get liveCancelTokenIds => _cancelTokens.keys.toSet();

  /// Throttle for progress ticks: Dio can fire dozens of callbacks per
  /// second, and every publish rebuilds the whole task list for every
  /// listener. A tick is published only when progress moved >= 1% or
  /// >= 200 ms passed since the last publish for that task. Terminal
  /// transitions (completed / error / cancelled) never go through here,
  /// so they are always published immediately.
  final Map<String, double> _lastPublishedProgress = {};
  final Map<String, DateTime> _lastPublishedAt = {};

  // Not final: build() re-assigns it on every invalidate (nothing reads
  // it today; kept for the startup-history signal).
  late Future<void> ready;

  /// Cancel a download
  void cancelDownload(String id) {
    final token = _cancelTokens.remove(id);
    if (token == null) return;
    token.cancel();
    _updateTask(id, (t) => t.copyWith(status: DownloadStatus.cancelled));
    _clearProgressThrottle(id);
  }

  /// 请求暂停的下载轮次，按 CancelToken 记（不按任务 id）：engine 的
  /// 取消清理据此保留 .part（用户取消才删）。按令牌记，暂停后立即恢
  /// 复时旧轮次的 finally 不会误消费新轮次的暂停标记（O6）。请求本身
  /// 只置一次，engine 的 finally 会把它消费掉。方法在
  /// download_engine.dart 的 mixin 里（要调 startDownload）。
  final Set<CancelToken> _pauseRequested = {};

  /// O1: last aggregate progress pushed to the foreground service.
  /// The count is tracked separately so adding/removing a task refreshes
  /// the text even when the rounded percent is unchanged.
  int _lastAggregateNotificationPercent = -1;
  int _lastNotificationCount = 0;

  void markMissingFile(String id) {
    _updateTask(
      id,
      (task) => task.copyWith(
        status: DownloadStatus.error,
        missingFile: true,
        error: 'File not found',
      ),
    );
  }

  /// Hook for the engine mixin: delete a removed task's staging traces.
  /// The base has nothing to delete; the override lives in the engine
  /// mixin, which owns the staging paths.
  Future<void> _deleteStagingTracesForTask(DownloadTask task) =>
      Future<void>.value();

  /// Marks an in-flight round as obsolete before removal starts awaiting.
  /// The engine override only records ids that still have a running round.
  void _markTaskRemoved(String id) {}

  /// Remove task and delete file
  Future<void> removeTask(String id) async {
    _markTaskRemoved(id);
    cancelDownload(id);
    // Idempotent delete: the task may already be gone (double tap on the
    // menu, history cleanup racing the UI). A missing task used to throw
    // and the caller showed "删除失败" for a perfectly successful delete.
    final matches = state.where((t) => t.id == id).toList();
    if (matches.isEmpty) return;
    final task = matches.first;

    // Delete file if exists (content:// URIs via ContentResolver).
    if (task.filePath != null) {
      await MediaStoreFiles.delete(task.filePath!);
    }

    // 进行中的任务没有已发布文件、也没有历史行，唯一的痕迹在暂存
    // 目录（.part / .meta / pending / download.json）——不删干净，
    // 下次启动 _recoverPartialDownloads 会把它当残片挂回 paused。
    await _deleteStagingTracesForTask(task);

    // Remove from persistent storage
    await _storage.removeFromDownloadHistory(id);

    // Remove from state
    state = state.where((t) => t.id != id).toList();
    _clearProgressThrottle(id);
    WebService.shared.markDownloadChanged();
  }

  void _updateOrAddTask(DownloadTask task) {
    if (state.any((t) => t.id == task.id)) {
      state = state.map((t) => t.id == task.id ? task : t).toList();
    } else {
      state = [...state, task];
      // A new pending row: the web page shows it as "downloading".
      WebService.shared.markDownloadChanged();
    }
  }

  /// Publishes one progress tick, throttled: a tick below 1.0 is only
  /// published when progress moved >= 1% since the last publish for
  /// this task, or >= 200 ms passed. A tick that reaches 1.0 always
  /// goes through immediately.
  void _updateProgress(String id, double progress) {
    // Late ticks from a cancelled/finished download must not republish
    // state: cancelDownload already flipped the status and cleared the
    // throttle maps, but chunks already queued in the stream keep
    // arriving for a moment.
    final token = _cancelTokens[id];
    if (token == null || token.isCancelled) return;
    // Throttle decision first, before the linear scan below: it only
    // reads the two bookkeeping maps, so a throttled tick (the common
    // case — this runs on every network chunk) costs no state scan.
    // The maps are only written after the status check passes, same
    // as before (review 2026-12-11).
    final now = DateTime.now();
    if (progress < 1.0) {
      final last = _lastPublishedProgress[id];
      final lastAt = _lastPublishedAt[id];
      if (last != null &&
          (progress - last).abs() < 0.01 &&
          lastAt != null &&
          now.difference(lastAt).inMilliseconds < 200) {
        return;
      }
    }
    // No firstOrNull dependency: avoid pulling in package:collection.
    DownloadTask? task;
    for (final t in state) {
      if (t.id == id) {
        task = t;
        break;
      }
    }
    if (task == null ||
        (task.status != DownloadStatus.downloading &&
            task.status != DownloadStatus.pending)) {
      return;
    }
    if (progress < 1.0) {
      _lastPublishedProgress[id] = progress;
      _lastPublishedAt[id] = now;
    }
    _updateTask(id, (t) => t.copyWith(progress: progress));
    // Aggregate notification follows the publish, not every chunk.
    _notifyDownloadProgress();
  }

  /// Drops the throttle bookkeeping for [id]; called when a task leaves
  /// the downloading state so the maps stay bounded.
  void _clearProgressThrottle(String id) {
    _lastPublishedProgress.remove(id);
    _lastPublishedAt.remove(id);
    _notifyDownloadProgress();
  }

  /// Push aggregate progress to the foreground-service notification.
  /// A single shared percent avoids concurrent tasks overwriting each
  /// other's throttle state or making the title jump between books.
  void _notifyDownloadProgress() {
    final summary = downloadNotificationSummary(state, _notificationLoc());
    if (summary.count == 0) {
      _lastAggregateNotificationPercent = -1;
      _lastNotificationCount = 0;
      return;
    }
    if ((summary.percent - _lastAggregateNotificationPercent).abs() < 5 &&
        summary.count == _lastNotificationCount) {
      return;
    }
    _lastAggregateNotificationPercent = summary.percent;
    _lastNotificationCount = summary.count;
    unawaited(DownloadForegroundService.updateProgress(summary.text));
  }

  /// Locale for the foreground notification. Reading [localeProvider]
  /// builds the locale notifier, whose initial state is a sync Hive
  /// read — when the settings box is not open (unit tests, early
  /// startup) that throws, and a cosmetic notification must never
  /// break the download operation that triggered it (removeTask
  /// reaches here via _clearProgressThrottle). Fall back to the
  /// system locale. HiveError is an Error, hence `on Object`.
  AppLocalizations _notificationLoc() {
    try {
      return lookupAppLocalizationsFor(ref.read(localeProvider));
    } on Object catch (error) {
      logIgnored('download_notification_locale', error);
      return lookupAppLocalizationsFor(null);
    }
  }

  /// 按标题搜索并按 id 认领（续传回填与历史封面回填共用）：命中返回
  /// 搜索结果里的完整 Book（hash/作者/封面），不中返回 null。
  Future<Book?> _searchMatchBook(Book target) async {
    try {
      final res = await _api.search(message: target.title, limit: 20);
      if (!res.success || res.data == null) return null;
      for (final candidate in res.data!) {
        if (candidate.id.toString() == target.id.toString()) {
          return candidate;
        }
      }
    } on Object catch (error) {
      logIgnored('download_search_match', error);
    }
    return null;
  }

  void _updateTask(String id, DownloadTask Function(DownloadTask) updater) {
    var webMeaningful = false;
    state = state.map((t) {
      if (t.id == id) {
        final next = updater(t);
        // Progress ticks keep these equal and are dropped; a real
        // transition (status / file appearing or vanishing / cover
        // backfill) is what the served snapshot can show.
        webMeaningful = next.status != t.status ||
            next.missingFile != t.missingFile ||
            next.filePath != t.filePath ||
            next.book.cover != t.book.cover;
        return next;
      }
      return t;
    }).toList();
    if (webMeaningful) WebService.shared.markDownloadChanged();
  }
}

class DownloadNotifier extends _DownloadNotifierBase
    with _DownloadPathsMixin, _DownloadEngineMixin, _DownloadHistoryMixin {
  @override
  List<DownloadTask> build() {
    // O1: wire the foreground-service notification's pause/cancel
    // actions to the engine — pause/cancel every active download.
    // Re-registered on every invalidate (build() re-runs), but the
    // assignment is idempotent.
    DownloadForegroundService.onAction = (action) {
      if (action == 'pause') {
        for (final id in _cancelTokens.keys.toList()) {
          pauseDownload(id);
        }
      } else if (action == 'cancel') {
        for (final id in _cancelTokens.keys.toList()) {
          cancelDownload(id);
        }
      }
    };
    // 新引擎启动：清掉上一个引擎死后可能留下的孤儿前台服务/通知
    // （每进程一次，见 DownloadForegroundService.cancelStale）。
    unawaited(DownloadForegroundService.cancelStale());
    // Load persisted download history on initialization; then scan the
    // staging dir for partial downloads (2026-11-21 中断修复) and hang
    // them back as paused tasks — 顺序执行，恢复能跳过历史里已完成的
    // 同 id 条目；最后给无封面的已完成条目按标题补一次作者/封面。
    ready = _loadDownloadHistory()
        .then((_) => _recoverPartialDownloads())
        .then((_) => _backfillMissingCovers());
    // Web 快照实时源的书架依赖：收藏增删 / 封面回填也推给运行中的
    // Web 服务（listen 不建立 rebuild 依赖，书架变化不会重建本引擎）。
    ref.listen(savedBooksProvider, (_, __) {
      WebService.shared.markDownloadChanged();
    });
    return [];
  }

  /// The current download tasks, for callers that hold the notifier
  /// directly (the web service's callbacks may run after the page's
  /// ref is dead, so they cannot use ref.read). Read-only view of
  /// [state].
  List<DownloadTask> get tasks => state;

  // ── Web 快照实时源（后台同步，不依赖任何页面挂载） ─────────────
  //
  // 快照构建和"下载到手机"回调原本住在 Web 服务页里：页面关掉（手机
  // 锁屏在口袋里继续下载）就没人推进快照，浏览器刷新看到的永远是
  // 服务启动那一刻的数据。下沉到引擎后，任务状态迁移 / 删除 / 书架
  // 变化经 [WebService.markDownloadChanged] 去抖，回调这里的构建器。

  /// Rebuilds the LAN web snapshot from live provider state. The short
  /// shelf wait mirrors the loader the web service screen used, for
  /// cold starts where the shelf is still reading from disk.
  Future<WebSnapshot> buildWebSnapshot() async {
    for (var i = 0; i < 40; i++) {
      final shelf = ref.read(savedBooksProvider);
      if (!shelf.isLoading) {
        return WebSnapshot.build(
          tasks: state,
          saved: shelf.valueOrNull ?? const <Book>[],
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    return WebSnapshot.build(
      tasks: state,
      saved: ref.read(savedBooksProvider).valueOrNull ?? const <Book>[],
    );
  }

  /// The web page's "download to this phone" trigger, with the dedup
  /// rules the screen's callback always had. The shelf is read per
  /// request, so a book saved seconds ago resolves immediately.
  Future<WebDownloadRequest> webRequestDownload(int bookId) async {
    final saved = ref.read(savedBooksProvider).valueOrNull ?? const <Book>[];
    Book? book;
    for (final b in saved) {
      if (b.id == bookId) {
        book = b;
        break;
      }
    }
    if (book == null) return WebDownloadRequest.notFound;
    for (final task in state) {
      if (task.book.id != bookId) continue;
      if (task.status == DownloadStatus.completed && !task.missingFile) {
        return WebDownloadRequest.alreadyDownloaded;
      }
      if (task.status == DownloadStatus.downloading ||
          task.status == DownloadStatus.pending ||
          task.status == DownloadStatus.paused) {
        return WebDownloadRequest.alreadyDownloading;
      }
    }
    // Fire and forget: startDownload returns the round's future, which
    // only settles when the whole file is down. The web page answers
    // "started" at once.
    unawaited(startDownload(book));
    return WebDownloadRequest.started;
  }
}

final downloadProvider = NotifierProvider<DownloadNotifier, List<DownloadTask>>(
  DownloadNotifier.new,
);

/// One download task by id. Watching this instead of [downloadProvider]
/// rebuilds a widget only when ITS task changes: [_updateTask] keeps the
/// identity of every untouched task, so `select` sees no change for them.
/// Use it in per-book widgets (action bars, list tiles) so one progress
/// tick no longer rebuilds every listener of the whole list.
final downloadTaskProvider = Provider.autoDispose.family<DownloadTask?, String>(
  (ref, id) {
    return ref.watch(
      downloadProvider.select((tasks) {
        for (final t in tasks) {
          if (t.id == id) return t;
        }
        return null;
      }),
    );
  },
);
