// Plain-text rendering for clipboard/share, ported from the Kotlin
// rewrite (core/errorreport/ErrorReportFormatter.kt). Labels stay
// Chinese like the Kotlin side: this text is for the developer, not
// localized UI.
import 'error_report_models.dart';

class ErrorReportFormatter {
  ErrorReportFormatter._();

  static String format(ErrorReport report) {
    final b = StringBuffer()
      ..writeln('=== zlibx 错误报告 ===')
      ..writeln('类型: ${report.severity.label} / ${report.category.label}')
      ..writeln('来源: ${report.source.isEmpty ? '(未知)' : report.source}')
      ..writeln('摘要: ${report.message.isEmpty ? '(无)' : report.message}')
      ..writeln('最近: ${formatTime(report.lastTimestamp)}');
    if (report.occurrenceCount > 1 ||
        report.timestamp != report.lastTimestamp) {
      b.writeln(
        '首次: ${formatTime(report.timestamp)}（共出现 ${report.occurrenceCount} 次）',
      );
    }
    b.writeln(
      '环境: zlibx ${report.appVersion} (${report.versionCode}) | '
      '${report.osVersion} | ${report.device}',
    );
    final network = report.networkState;
    if (network != null && network.isNotEmpty) b.writeln('网络: $network');
    if (report.extras.isNotEmpty) {
      b.writeln('附加信息:');
      report.extras.forEach((k, v) => b.writeln('  $k = $v'));
    }
    if (report.breadcrumbs.isNotEmpty) {
      b.writeln('操作轨迹（最近 ${report.breadcrumbs.length} 条）:');
      for (final crumb in report.breadcrumbs.takeLast(30)) {
        b.writeln(
          '  ${formatTime(crumb.timestamp)} [${crumb.category}] ${crumb.message}',
        );
      }
    }
    if (report.stackTrace.isNotEmpty) {
      b
        ..writeln('堆栈:')
        ..writeln(report.stackTrace.trimRight());
    }
    if (report.fingerprint.isNotEmpty) {
      b.writeln('指纹: ${report.fingerprint.take(24)}');
    }
    return b.toString().trimRight();
  }

  static String formatAll(List<ErrorReport> reports) {
    if (reports.isEmpty) return '';
    final first = reports
        .map((r) => r.timestamp)
        .reduce((a, b) => a < b ? a : b);
    final last = reports
        .map((r) => r.lastTimestamp)
        .reduce((a, b) => a > b ? a : b);
    final header =
        'zlibx 错误报告汇总（共 ${reports.length} 条，'
        '首次时间 ${formatTime(first)}，最近时间 ${formatTime(last)}）';
    final divider = '\n\n${'-' * 48}\n\n';
    return header + divider + reports.map(format).join(divider);
  }

  static String formatSummary(List<ErrorReport> reports, {int limit = 5}) {
    if (reports.isEmpty) return '  （无错误记录）';
    return reports.take(limit).map((report) {
      final count = report.occurrenceCount > 1
          ? ' ×${report.occurrenceCount}'
          : '';
      return '  ${formatTime(report.lastTimestamp)} '
          '[${report.category.label}] '
          '${report.source.isEmpty ? '?' : report.source}$count: '
          '${report.message.take(120)}';
    }).join('\n');
  }

  static String formatTime(int millis) {
    final d = DateTime.fromMillisecondsSinceEpoch(millis);
    String p(int v) => v.toString().padLeft(2, '0');
    return '${d.year}-${p(d.month)}-${p(d.day)} '
        '${p(d.hour)}:${p(d.minute)}:${p(d.second)}';
  }

  static String formatShortTime(int millis) {
    final d = DateTime.fromMillisecondsSinceEpoch(millis);
    String p(int v) => v.toString().padLeft(2, '0');
    return '${p(d.month)}-${p(d.day)} ${p(d.hour)}:${p(d.minute)}';
  }
}

extension<T> on List<T> {
  List<T> takeLast(int n) => length <= n ? this : sublist(length - n);
}

extension on String {
  String take(int n) => length <= n ? this : substring(0, n);
}
