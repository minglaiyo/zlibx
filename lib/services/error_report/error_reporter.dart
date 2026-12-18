// App-level error reporting entry point, ported from the Kotlin
// rewrite (core/errorreport/ErrorReporter.kt).
//
// Sources wired in this app:
// 1. Global hooks (bootstrap.installGlobalErrorHooks): FlutterError
//    and PlatformDispatcher uncaught errors;
// 2. Explicit reportThrowable/reportMessage calls from feature code
//    (download failures, startup warm-up, ...).
//
// Every report carries version/device environment, the latest
// network summary and the breadcrumb snapshot, and is sanitized
// before it touches disk. Reporting itself never throws — the
// report system must not become a new crash source. Reports filed
// before [attach] (store not open yet) are queued and flushed.
import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../utils/app_log.dart';
import 'breadcrumb_buffer.dart';
import 'error_fingerprint.dart';
import 'error_report_models.dart';
import 'error_report_store.dart';
import 'error_sanitizer.dart';

class ErrorReporter {
  ErrorReporter({BreadcrumbBuffer? breadcrumbs, int Function()? clock})
    : breadcrumbs = breadcrumbs ?? BreadcrumbBuffer(),
      _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch);

  /// Global instance for call sites without injection (global error
  /// hooks, navigation observer). Created at startup, store attached
  /// once Hive is open.
  static final ErrorReporter global = ErrorReporter();

  final BreadcrumbBuffer breadcrumbs;
  final int Function() _clock;

  ErrorReportStore? _store;
  ErrorEnvironment _environment = const ErrorEnvironment();
  Future<String?> Function()? _networkSummary;
  final List<Future<void> Function()> _pending = [];
  int _idCounter = 0;

  bool get isAttached => _store != null;

  void attach({
    required ErrorReportStore store,
    required ErrorEnvironment environment,
    Future<String?> Function()? networkSummary,
  }) {
    _store = store;
    _environment = environment;
    _networkSummary = networkSummary;
    final pending = List.of(_pending);
    _pending.clear();
    for (final job in pending) {
      unawaited(job());
    }
  }

  void breadcrumb(String category, String message) {
    try {
      breadcrumbs.add(category, message);
    } on Object {
      // Never let reporting break the caller.
    }
  }

  List<ErrorReport> listReports() {
    try {
      return _store?.all() ?? const [];
    } on Object {
      return const [];
    }
  }

  int reportCount() {
    try {
      return _store?.count() ?? 0;
    } on Object {
      return 0;
    }
  }

  Future<void> deleteReport(String id) async {
    try {
      await _store?.delete(id);
    } on Object {
      // Best-effort.
    }
  }

  Future<void> clearReports() async {
    try {
      await _store?.clear();
    } on Object {
      // Best-effort.
    }
  }

  /// Report an arbitrary error. Category is inferred from the error
  /// type unless given; crashes pass [ErrorCategory.crash] +
  /// [ErrorSeverity.fatal] from the global hooks.
  void reportThrowable(
    Object error, {
    StackTrace? stack,
    required String source,
    ErrorCategory? category,
    ErrorSeverity severity = ErrorSeverity.error,
    Map<String, String> extras = const {},
  }) {
    // User-initiated cancellation is not an error (Kotlin filters
    // AppError.Cancelled the same way).
    if (error is DioException && error.type == DioExceptionType.cancel) {
      return;
    }
    final resolvedCategory = category ?? categorize(error);
    final message = ErrorSanitizer.sanitize(
      _messageOf(error),
      ErrorSanitizer.maxMessageLength,
    );
    final stackText = ErrorSanitizer.sanitize(
      stack?.toString() ?? '',
      ErrorSanitizer.maxTextLength,
    );
    _enqueue(
      severity: severity,
      category: resolvedCategory,
      source: source,
      message: message,
      stackTrace: stackText,
      fingerprint: ErrorFingerprint.compute(
        category: resolvedCategory,
        source: source,
        error: error,
        stack: stack,
        message: message,
      ),
      extras: extras,
    );
  }

  /// Report a plain error description with no exception object.
  void reportMessage(
    String message, {
    required String source,
    ErrorCategory category = ErrorCategory.unknown,
    ErrorSeverity severity = ErrorSeverity.error,
    Map<String, String> extras = const {},
  }) {
    final clean = ErrorSanitizer.sanitize(
      message,
      ErrorSanitizer.maxMessageLength,
    );
    _enqueue(
      severity: severity,
      category: category,
      source: source,
      message: clean,
      stackTrace: '',
      fingerprint: ErrorFingerprint.compute(
        category: category,
        source: source,
        message: message,
      ),
      extras: extras,
    );
  }

  void _enqueue({
    required ErrorSeverity severity,
    required ErrorCategory category,
    required String source,
    required String message,
    required String stackTrace,
    required String fingerprint,
    required Map<String, String> extras,
  }) {
    final now = _clock();
    final crumbs = breadcrumbs.snapshot();
    Future<void> job() async {
      try {
        final store = _store;
        if (store == null) return;
        String? network;
        try {
          network = await _networkSummary?.call();
        } on Object {
          network = null;
        }
        final report = ErrorReport(
          id: _newId(now),
          timestamp: now,
          severity: severity,
          category: category,
          source: ErrorSanitizer.sanitize(source, 120),
          message: message,
          stackTrace: stackTrace,
          fingerprint: fingerprint,
          appVersion: _environment.appVersion,
          versionCode: _environment.versionCode,
          osVersion: _environment.osVersion,
          device: _environment.device,
          networkState: (network == null || network.isEmpty)
              ? null
              : ErrorSanitizer.sanitize(network, 200),
          extras: ErrorSanitizer.sanitizeExtras(extras),
          breadcrumbs: crumbs,
        );
        final stored = await store.record(report);
        AppLog.debug(
          '${stored.severity.name} ${stored.category.name} '
          '${stored.source}: ${stored.message} '
          '(x${stored.occurrenceCount})',
          tag: 'error-report',
        );
      } on Object {
        // Reporting must never throw into the caller.
      }
    }

    if (_store == null) {
      // Cap the pre-attach queue so a broken startup cannot grow it.
      if (_pending.length < 20) _pending.add(job);
    } else {
      unawaited(job());
    }
  }

  String _newId(int now) {
    _idCounter++;
    final rand = Random().nextInt(1 << 30).toRadixString(16);
    return '$now-$_idCounter-$rand';
  }

  static String _messageOf(Object error) {
    if (error is DioException) {
      final code = error.response?.statusCode;
      final base = error.message ?? error.type.name;
      return code == null ? base : 'HTTP $code $base';
    }
    final text = error.toString();
    return text.isEmpty ? error.runtimeType.toString() : text;
  }

  static ErrorCategory categorize(Object error) {
    if (error is DioException) {
      final code = error.response?.statusCode;
      if (code == 401 || code == 403) return ErrorCategory.auth;
      return ErrorCategory.network;
    }
    if (error is SocketException || error is HttpException) {
      return ErrorCategory.network;
    }
    if (error is FormatException) return ErrorCategory.parse;
    if (error is FileSystemException) return ErrorCategory.storage;
    if (error is FlutterError) return ErrorCategory.ui;
    return ErrorCategory.unknown;
  }
}
