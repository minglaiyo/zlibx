// Local report storage. Kotlin used one JSON file per report under
// filesDir; Flutter keeps the same shape inside a dedicated Hive box
// (key = report id, value = JSON string), which the app already
// opens before the first frame. Merge window, cap and expiry match
// the Kotlin store (60s / 80 reports / 30 days).
import 'dart:convert';

import 'package:hive_ce/hive_ce.dart';

import 'error_report_models.dart';

class ErrorReportStore {
  ErrorReportStore(
    this._box, {
    this.maxReports = defaultMaxReports,
    this.maxAgeMillis = defaultMaxAgeMillis,
    this.mergeWindowMillis = defaultMergeWindowMillis,
    int Function()? clock,
  }) : _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch);

  static const int defaultMaxReports = 80;
  static const int defaultMaxAgeMillis = 30 * 24 * 60 * 60 * 1000;
  static const int defaultMergeWindowMillis = 60000;

  final Box<dynamic> _box;
  final int maxReports;
  final int maxAgeMillis;
  final int mergeWindowMillis;
  final int Function() _clock;

  /// Write one report, folding same-fingerprint repeats inside the
  /// merge window into the existing record. Returns what was stored.
  Future<ErrorReport> record(ErrorReport report) async {
    final now = _clock();
    ErrorReport? existing;
    if (report.fingerprint.isNotEmpty) {
      for (final candidate in _allUnlocked()) {
        final age = now - candidate.lastTimestamp;
        if (candidate.fingerprint == report.fingerprint &&
            age >= 0 &&
            age < mergeWindowMillis) {
          existing = candidate;
          break;
        }
      }
    }
    final stored = existing == null
        ? report
        : existing.copyWith(
            lastTimestamp: now,
            occurrenceCount:
                existing.occurrenceCount + report.occurrenceCount,
            message: report.message.isEmpty
                ? existing.message
                : report.message,
            stackTrace: report.stackTrace.length > existing.stackTrace.length
                ? report.stackTrace
                : existing.stackTrace,
            extras: {...existing.extras, ...report.extras},
            breadcrumbs: report.breadcrumbs.isEmpty
                ? existing.breadcrumbs
                : report.breadcrumbs,
            networkState: report.networkState ?? existing.networkState,
          );
    await _box.put(stored.id, jsonEncode(stored.toJson()));
    await _prune(now);
    return stored;
  }

  /// All reports, most recent first. Corrupt entries are skipped.
  List<ErrorReport> all() {
    final reports = _allUnlocked()
      ..sort((a, b) => b.lastTimestamp.compareTo(a.lastTimestamp));
    return reports;
  }

  int count() => _box.length;

  Future<void> delete(String id) => _box.delete(id);

  Future<void> clear() => _box.clear();

  List<ErrorReport> _allUnlocked() {
    final out = <ErrorReport>[];
    for (final value in _box.values) {
      try {
        final decoded = value is String ? jsonDecode(value) : value;
        final report = ErrorReport.fromJson(decoded);
        if (report != null) out.add(report);
      } on Object {
        // Skip corrupt entries, keep the rest readable.
      }
    }
    return out;
  }

  Future<void> _prune(int now) async {
    final reports = _allUnlocked();
    final alive = <ErrorReport>[];
    for (final report in reports) {
      if (now - report.lastTimestamp > maxAgeMillis) {
        await _box.delete(report.id);
      } else {
        alive.add(report);
      }
    }
    alive.sort((a, b) => b.lastTimestamp.compareTo(a.lastTimestamp));
    for (final report in alive.skip(maxReports)) {
      await _box.delete(report.id);
    }
  }
}
