// Unified network-failure reporting, ported from the Kotlin
// rewrite's NetworkClient.fail() + LoggingInterceptor.
//
// Every network failure funnels through [reportNetworkFailure]:
// - app-side Dio clients via [NetworkErrorReportInterceptor]
//   (wired in createDio, lib/services/http_client.dart);
// - the Z-Library vendor client via its onNetworkFailure hook
//   (vendor/olib_api_plugin, called from the _fromError funnel),
//   wired in zlibrary_provider.dart. The vendor Dio stays private
//   and its interface behaviour is unchanged when the hook is null,
//   matching the existing resolveCacheLookup hook pattern.
//
// What is reported (Kotlin parity): transport failures (connect /
// timeout / TLS / IO) and non-2xx HTTP answers, category NETWORK
// (401/403 -> AUTH, same as Kotlin's AppError.Auth). What is not:
// user cancellation and quota exhaustion ("daily limit" is a
// business state, not a bug). Probe / speed-test clients opt out
// at createDio — dead-mirror failures there are expected and would
// flood the store; download streams opt out because the download
// engine already reports them as DOWNLOAD.
//
// No extra sampling: the store's fingerprint + 60s merge window
// folds repeats (source carries the path template, message carries
// no host/query, so the same endpoint failing across mirrors is
// one fingerprint), same as Kotlin, which has no sampler either.
//
// Privacy: extras carry method, host, path template, status code,
// failure kind and elapsed time only. The query string is dropped
// entirely (stricter than Kotlin's sanitizeUrl, which keeps
// non-sensitive params), path segments that look like ids/hashes
// are templated, and headers/bodies never leave the request.
import 'package:dio/dio.dart';

import 'error_report_models.dart';
import 'error_reporter.dart';

/// The reportable shape of one network failure, or null when the
/// failure must not be reported (cancel / quota). Split from the
/// reporting call so the decision + extras are unit-testable.
class NetworkFailureReport {
  const NetworkFailureReport({
    required this.source,
    required this.category,
    required this.message,
    required this.extras,
    required this.breadcrumb,
  });

  final String source;
  final ErrorCategory category;
  final String message;
  final Map<String, String> extras;

  /// Kotlin LoggingInterceptor line: `METHOD host/path -> 503 in
  /// 123ms` / `-> failed after 123ms: connectionTimeout`.
  final String breadcrumb;
}

/// Classify + shape [error]; null = do not report.
NetworkFailureReport? networkFailureReport(
  DioException error, {
  int? elapsedMs,
}) {
  if (error.type == DioExceptionType.cancel) return null;
  if (_isQuotaExhausted(error)) return null;

  final options = error.requestOptions;
  final method = options.method.toUpperCase();
  final uri = options.uri;
  final path = templatePath(uri.path);
  final status = error.response?.statusCode;
  final kind = _networkKind(error, status);
  final category = (status == 401 || status == 403)
      ? ErrorCategory.auth
      : ErrorCategory.network;
  final elapsed = elapsedMs == null ? '' : ' in ${elapsedMs}ms';
  final breadcrumb = status != null
      ? '$method ${uri.host}$path -> $status$elapsed'
      : '$method ${uri.host}$path -> failed'
            '${elapsedMs == null ? '' : ' after ${elapsedMs}ms'}'
            ': ${error.type.name}';
  return NetworkFailureReport(
    // Kotlin: "network:METHOD encodedPath".
    source: 'network:$method $path',
    category: category,
    // Stable across mirrors/hosts so the merge window folds an
    // outage into one report; no URL, query or body text.
    message: status != null ? 'HTTP $status ($kind)' : '$kind failure',
    extras: {
      'method': method,
      'host': uri.host,
      'path': path,
      'networkKind': kind,
      if (status != null) 'httpCode': '$status',
      if (elapsedMs != null) 'elapsedMs': '$elapsedMs',
    },
    breadcrumb: breadcrumb,
  );
}

/// Report [error] if it is reportable; always breadcrumb the
/// failure line first (Kotlin LoggingInterceptor does both).
void reportNetworkFailure(
  DioException error, {
  int? elapsedMs,
  ErrorReporter? reporter,
}) {
  final report = networkFailureReport(error, elapsedMs: elapsedMs);
  if (report == null) return;
  final target = reporter ?? ErrorReporter.global;
  target.breadcrumb('net', report.breadcrumb);
  target.reportMessage(
    report.message,
    source: report.source,
    category: report.category,
    extras: report.extras,
  );
}

/// Path with id-like segments templated: pure numbers -> {id},
/// long hex/base64-ish tokens (book hashes, session-ish segments)
/// -> {hash}. Keeps the endpoint shape for diagnosis and
/// fingerprinting without carrying per-book/per-user values.
String templatePath(String path) {
  if (path.isEmpty) return '/';
  return path
      .split('/')
      .map((segment) {
        if (segment.isEmpty) return segment;
        if (RegExp(r'^\d+$').hasMatch(segment)) return '{id}';
        if (segment.length >= 16 &&
            RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(segment) &&
            RegExp(r'\d').hasMatch(segment)) {
          return '{hash}';
        }
        return segment;
      })
      .join('/');
}

/// Kotlin NetworkKind alignment (AppErrors.fromHttp/fromThrowable):
/// 401/403 auth (handled by category), 408 timeout, 429 rate
/// limited, 5xx server, other 4xx client; transport timeout / TLS
/// / connection / IO.
String _networkKind(DioException error, int? status) {
  switch (error.type) {
    case DioExceptionType.connectionTimeout:
    case DioExceptionType.sendTimeout:
    case DioExceptionType.receiveTimeout:
    case DioExceptionType.transformTimeout:
      return 'timeout';
    case DioExceptionType.badCertificate:
      return 'tls';
    case DioExceptionType.connectionError:
      return 'connection';
    case DioExceptionType.badResponse:
      if (status == 408) return 'timeout';
      if (status == 429) return 'rateLimited';
      if (status != null && status >= 500) return 'server';
      if (status != null && status >= 400) return 'client';
      return 'http';
    case DioExceptionType.cancel:
    case DioExceptionType.unknown:
      return 'io';
  }
}

/// Quota exhaustion is a business state (Kotlin download path and
/// the Flutter download engine both skip it). The server spells it
/// "daily limit" in the JSON error body (zlib_error.dart
/// classifyZlibError); check body + message, never report the text.
bool _isQuotaExhausted(DioException error) {
  final data = error.response?.data;
  final text = '${error.message ?? ''} ${data is String ? data : ''}'
      .toLowerCase();
  return text.contains('daily limit');
}

/// Dio interceptor for app-side clients (createDio): breadcrumbs
/// every request line and reports failures through
/// [reportNetworkFailure]. Added after DiamWallInterceptor so a
/// wall solve that resolves the error does not also file a report.
/// Never touches headers or bodies.
class NetworkErrorReportInterceptor extends Interceptor {
  NetworkErrorReportInterceptor({ErrorReporter? reporter})
    : _reporter = reporter;

  final ErrorReporter? _reporter;
  static const String _startKey = 'errorReportStartMs';

  ErrorReporter get _target => _reporter ?? ErrorReporter.global;

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    options.extra[_startKey] = DateTime.now().millisecondsSinceEpoch;
    handler.next(options);
  }

  @override
  void onResponse(
    Response<dynamic> response,
    ResponseInterceptorHandler handler,
  ) {
    final options = response.requestOptions;
    final elapsed = _elapsedMs(options);
    _target.breadcrumb(
      'net',
      '${options.method.toUpperCase()} '
      '${options.uri.host}${templatePath(options.uri.path)} '
      '-> ${response.statusCode}'
      '${elapsed == null ? '' : ' in ${elapsed}ms'}',
    );
    handler.next(response);
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    reportNetworkFailure(
      err,
      elapsedMs: _elapsedMs(err.requestOptions),
      reporter: _reporter,
    );
    handler.next(err);
  }

  int? _elapsedMs(RequestOptions options) {
    final start = options.extra[_startKey];
    if (start is! int) return null;
    return DateTime.now().millisecondsSinceEpoch - start;
  }
}
