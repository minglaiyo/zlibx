// Error report data model, ported from the Kotlin rewrite
// (core/errorreport/ErrorReportModels.kt). Field names in JSON match
// the Kotlin side so a report exported from either app reads the same.
enum ErrorSeverity {
  fatal('崩溃'),
  error('错误'),
  warning('警告');

  const ErrorSeverity(this.label);
  final String label;

  static ErrorSeverity fromName(String? name) => values.firstWhere(
    (e) => e.name.toUpperCase() == name?.toUpperCase(),
    orElse: () => ErrorSeverity.error,
  );
}

enum ErrorCategory {
  crash('崩溃'),
  network('网络'),
  auth('账号'),
  parse('解析'),
  storage('存储'),
  download('下载'),
  ui('界面'),
  unknown('未知');

  const ErrorCategory(this.label);
  final String label;

  static ErrorCategory fromName(String? name) => values.firstWhere(
    (e) => e.name.toUpperCase() == name?.toUpperCase(),
    orElse: () => ErrorCategory.unknown,
  );
}

/// One breadcrumb: a key action taken before the error (navigation,
/// network result, download state change).
class ErrorBreadcrumb {
  final int timestamp;
  final String category;
  final String message;

  const ErrorBreadcrumb({
    required this.timestamp,
    required this.category,
    required this.message,
  });

  Map<String, dynamic> toJson() => {
    'timestamp': timestamp,
    'category': category,
    'message': message,
  };

  static ErrorBreadcrumb? fromJson(Object? raw) {
    if (raw is! Map) return null;
    return ErrorBreadcrumb(
      timestamp: (raw['timestamp'] as num?)?.toInt() ?? 0,
      category: raw['category']?.toString() ?? '',
      message: raw['message']?.toString() ?? '',
    );
  }
}

/// One persisted error report. Same-fingerprint repeats inside the
/// merge window fold into one record, counted by [occurrenceCount].
class ErrorReport {
  final String id;
  final int timestamp;
  final int lastTimestamp;
  final int occurrenceCount;
  final ErrorSeverity severity;
  final ErrorCategory category;
  final String source;
  final String message;
  final String stackTrace;
  final String fingerprint;
  final String appVersion;
  final int versionCode;
  final String osVersion;
  final String device;
  final String? networkState;
  final Map<String, String> extras;
  final List<ErrorBreadcrumb> breadcrumbs;

  const ErrorReport({
    required this.id,
    required this.timestamp,
    int? lastTimestamp,
    this.occurrenceCount = 1,
    this.severity = ErrorSeverity.error,
    this.category = ErrorCategory.unknown,
    this.source = '',
    this.message = '',
    this.stackTrace = '',
    this.fingerprint = '',
    this.appVersion = '',
    this.versionCode = 0,
    this.osVersion = '',
    this.device = '',
    this.networkState,
    this.extras = const {},
    this.breadcrumbs = const [],
  }) : lastTimestamp = lastTimestamp ?? timestamp;

  ErrorReport copyWith({
    int? lastTimestamp,
    int? occurrenceCount,
    String? message,
    String? stackTrace,
    String? networkState,
    Map<String, String>? extras,
    List<ErrorBreadcrumb>? breadcrumbs,
  }) => ErrorReport(
    id: id,
    timestamp: timestamp,
    lastTimestamp: lastTimestamp ?? this.lastTimestamp,
    occurrenceCount: occurrenceCount ?? this.occurrenceCount,
    severity: severity,
    category: category,
    source: source,
    message: message ?? this.message,
    stackTrace: stackTrace ?? this.stackTrace,
    fingerprint: fingerprint,
    appVersion: appVersion,
    versionCode: versionCode,
    osVersion: osVersion,
    device: device,
    networkState: networkState ?? this.networkState,
    extras: extras ?? this.extras,
    breadcrumbs: breadcrumbs ?? this.breadcrumbs,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'timestamp': timestamp,
    'lastTimestamp': lastTimestamp,
    'occurrenceCount': occurrenceCount,
    'severity': severity.name.toUpperCase(),
    'category': category.name.toUpperCase(),
    'source': source,
    'message': message,
    'stackTrace': stackTrace,
    'fingerprint': fingerprint,
    'appVersion': appVersion,
    'versionCode': versionCode,
    // Kotlin name kept for cross-app readability.
    'androidVersion': osVersion,
    'device': device,
    'networkState': networkState,
    'extras': extras,
    'breadcrumbs': breadcrumbs.map((b) => b.toJson()).toList(),
  };

  static ErrorReport? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id']?.toString() ?? '';
    if (id.isEmpty) return null;
    final timestamp = (raw['timestamp'] as num?)?.toInt() ?? 0;
    final extrasRaw = raw['extras'];
    final crumbsRaw = raw['breadcrumbs'];
    return ErrorReport(
      id: id,
      timestamp: timestamp,
      lastTimestamp:
          (raw['lastTimestamp'] as num?)?.toInt() ?? timestamp,
      occurrenceCount:
          ((raw['occurrenceCount'] as num?)?.toInt() ?? 1).clamp(1, 1 << 30),
      severity: ErrorSeverity.fromName(raw['severity']?.toString()),
      category: ErrorCategory.fromName(raw['category']?.toString()),
      source: raw['source']?.toString() ?? '',
      message: raw['message']?.toString() ?? '',
      stackTrace: raw['stackTrace']?.toString() ?? '',
      fingerprint: raw['fingerprint']?.toString() ?? '',
      appVersion: raw['appVersion']?.toString() ?? '',
      versionCode: (raw['versionCode'] as num?)?.toInt() ?? 0,
      osVersion:
          raw['androidVersion']?.toString() ??
          raw['osVersion']?.toString() ??
          '',
      device: raw['device']?.toString() ?? '',
      networkState: raw['networkState']?.toString(),
      extras: extrasRaw is Map
          ? extrasRaw.map(
              (k, v) => MapEntry(k.toString(), v?.toString() ?? ''),
            )
          : const {},
      breadcrumbs: crumbsRaw is List
          ? crumbsRaw
                .map(ErrorBreadcrumb.fromJson)
                .whereType<ErrorBreadcrumb>()
                .toList()
          : const [],
    );
  }
}

/// App/device environment attached to every report.
class ErrorEnvironment {
  final String appVersion;
  final int versionCode;
  final String osVersion;
  final String device;

  const ErrorEnvironment({
    this.appVersion = '',
    this.versionCode = 0,
    this.osVersion = '',
    this.device = '',
  });
}
