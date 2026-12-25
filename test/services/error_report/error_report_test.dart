// Error report system ported from the Kotlin rewrite: sanitizer,
// fingerprint, breadcrumb ring, store merge/prune.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:dio/dio.dart';
import 'package:hive_ce/hive_ce.dart';
import 'package:zlibx/services/error_report/breadcrumb_buffer.dart';
import 'package:zlibx/services/error_report/error_fingerprint.dart';
import 'package:zlibx/services/error_report/error_report_formatter.dart';
import 'package:zlibx/services/error_report/error_report_models.dart';
import 'package:zlibx/services/error_report/error_report_store.dart';
import 'package:zlibx/services/error_report/error_reporter.dart';
import 'package:zlibx/services/error_report/network_error_report.dart';
import 'package:zlibx/services/error_report/error_sanitizer.dart';

void main() {
  group('ErrorSanitizer', () {
    test('masks cookie/authorization headers and bearer tokens', () {
      final out = ErrorSanitizer.sanitize(
        'Cookie: remix_userkey=abc123; session=x\n'
        'Authorization: Bearer secrettoken\n'
        'failed',
      );
      expect(out, isNot(contains('abc123')));
      expect(out, isNot(contains('secrettoken')));
      expect(out, contains('failed'));
    });

    test('masks session params, query tokens, userinfo and email', () {
      final out = ErrorSanitizer.sanitize(
        'GET https://user:pass@host.example/dl?t=tok123&book=42 '
        'remix_userid=35899435 mail me at someone@example.com',
      );
      expect(out, isNot(contains('tok123')));
      expect(out, isNot(contains('35899435')));
      expect(out, isNot(contains('someone@example.com')));
      expect(out, isNot(contains('user:pass')));
      expect(out, contains('book=42'));
    });

    test('masks JSON secret fields', () {
      final out = ErrorSanitizer.sanitize(
        '{"password":"hunter2","title":"keep"}',
      );
      expect(out, isNot(contains('hunter2')));
      expect(out, contains('keep'));
    });

    test('extras: sensitive keys forced to ***', () {
      final out = ErrorSanitizer.sanitizeExtras({
        'token': 'abc',
        'method': 'GET',
        'url': 'https://h.example/x?key=zzz',
      });
      expect(out['token'], '***');
      expect(out['method'], 'GET');
      expect(out['url'], isNot(contains('zzz')));
    });

    test('truncates overlong text', () {
      final out = ErrorSanitizer.sanitize('a' * 100, 10);
      expect(out.length, lessThan(30));
      expect(out, contains('已截断'));
    });
  });

  group('ErrorFingerprint', () {
    test('same stack modulo line numbers gives same fingerprint', () {
      final a = ErrorFingerprint.compute(
        category: ErrorCategory.network,
        source: 'net',
        error: StateError('x'),
        stack: StackTrace.fromString(
          '#0 Foo.bar (package:zlibx/services/foo.dart:10:5)\n'
          '#1 Baz.qux (package:zlibx/services/baz.dart:20:5)',
        ),
        message: 'x',
      );
      final b = ErrorFingerprint.compute(
        category: ErrorCategory.network,
        source: 'net',
        error: StateError('y'),
        stack: StackTrace.fromString(
          '#0 Foo.bar (package:zlibx/services/foo.dart:99:5)\n'
          '#1 Baz.qux (package:zlibx/services/baz.dart:88:5)',
        ),
        message: 'y',
      );
      expect(a, b);
      expect(a.length, 64);
    });

    test('message fallback normalizes digits', () {
      final a = ErrorFingerprint.compute(
        category: ErrorCategory.unknown,
        source: 's',
        message: 'failed after 3 retries',
      );
      final b = ErrorFingerprint.compute(
        category: ErrorCategory.unknown,
        source: 's',
        message: 'failed after 9 retries',
      );
      expect(a, b);
    });
  });

  group('BreadcrumbBuffer', () {
    test('keeps only the newest maxSize, sanitized', () {
      var now = 0;
      final buffer = BreadcrumbBuffer(maxSize: 3, clock: () => ++now);
      for (var i = 0; i < 5; i++) {
        buffer.add('nav', '/route$i token=secret$i');
      }
      final items = buffer.snapshot();
      expect(items.length, 3);
      expect(items.first.message, contains('/route2'));
      expect(items.last.message, isNot(contains('secret4')));
    });
  });

  group('ErrorReportStore', () {
    late Directory dir;
    late Box<dynamic> box;
    var now = 1000000;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('error_reports');
      Hive.init(dir.path);
      box = await Hive.openBox('error_reports_test');
      now = 1000000;
    });

    tearDown(() async {
      await box.close();
      await Hive.close();
      await dir.delete(recursive: true);
    });

    ErrorReport report(String id, String fingerprint) => ErrorReport(
      id: id,
      timestamp: now,
      fingerprint: fingerprint,
      message: 'boom $id',
    );

    test('same fingerprint inside merge window folds and counts', () async {
      final store = ErrorReportStore(box, clock: () => now);
      await store.record(report('a', 'fp1'));
      now += 1000;
      final merged = await store.record(report('b', 'fp1'));
      expect(merged.id, 'a');
      expect(merged.occurrenceCount, 2);
      expect(store.count(), 1);
      // Outside the window it is a new record.
      now += ErrorReportStore.defaultMergeWindowMillis + 1;
      await store.record(report('c', 'fp1'));
      expect(store.count(), 2);
    });

    test('prunes beyond maxReports and past max age', () async {
      final store = ErrorReportStore(
        box,
        maxReports: 2,
        maxAgeMillis: 10000,
        clock: () => now,
      );
      await store.record(report('old', 'fp-old'));
      now += 20000; // old expires on next write
      await store.record(report('n1', 'fp1'));
      now += 1;
      await store.record(report('n2', 'fp2'));
      now += 1;
      await store.record(report('n3', 'fp3'));
      final ids = store.all().map((r) => r.id).toList();
      expect(ids, ['n3', 'n2']);
    });

    test('corrupt entries are skipped, delete/clear work', () async {
      final store = ErrorReportStore(box, clock: () => now);
      await box.put('junk', 'not json');
      await store.record(report('a', 'fp1'));
      expect(store.all().length, 1);
      await store.delete('a');
      expect(store.all(), isEmpty);
      await store.record(report('b', 'fp2'));
      await store.clear();
      expect(store.count(), 0);
    });
  });

  group('ErrorReportFormatter', () {
    test('format includes context, formatAll joins', () {
      final report = ErrorReport(
        id: 'x',
        timestamp: 0,
        occurrenceCount: 3,
        severity: ErrorSeverity.fatal,
        category: ErrorCategory.crash,
        source: 'platform',
        message: 'boom',
        fingerprint: 'abcdef0123456789abcdef0123456789',
        appVersion: '1.7.5',
        versionCode: 10705,
      );
      final text = ErrorReportFormatter.format(report);
      expect(text, contains('崩溃'));
      expect(text, contains('共出现 3 次'));
      expect(text, contains('1.7.5 (10705)'));
      expect(ErrorReportFormatter.formatAll([report, report]),
          contains('共 2 条'));
      expect(ErrorReportFormatter.formatSummary([]), contains('无错误记录'));
    });
  });

  group('network failure reporting', () {
    DioException failure({
      DioExceptionType type = DioExceptionType.connectionError,
      int? status,
      Object? data,
      String path = '/eapi/book/35899435/abcdef0123456789',
    }) {
      final options = RequestOptions(
        path: 'https://mirror.example$path?t=secrettoken&key=zzz',
        method: 'GET',
      );
      return DioException(
        requestOptions: options,
        type: type,
        response: status == null
            ? null
            : Response<dynamic>(
                requestOptions: options,
                statusCode: status,
                data: data,
              ),
      );
    }

    test('transport failure reports NETWORK with templated path', () {
      final report = networkFailureReport(
        failure(type: DioExceptionType.receiveTimeout),
        elapsedMs: 30000,
      )!;
      expect(report.category, ErrorCategory.network);
      expect(report.source, 'network:GET /eapi/book/{id}/{hash}');
      expect(report.extras['host'], 'mirror.example');
      expect(report.extras['networkKind'], 'timeout');
      expect(report.extras['elapsedMs'], '30000');
      // No query, token or raw id/hash anywhere.
      final all = '${report.source} ${report.message} '
          '${report.extras} ${report.breadcrumb}';
      expect(all, isNot(contains('secrettoken')));
      expect(all, isNot(contains('35899435')));
      expect(all, isNot(contains('abcdef0123456789')));
      expect(all, isNot(contains('?')));
    });

    test('HTTP status maps kind and auth category', () {
      final server = networkFailureReport(
        failure(type: DioExceptionType.badResponse, status: 503),
      )!;
      expect(server.category, ErrorCategory.network);
      expect(server.extras['networkKind'], 'server');
      expect(server.extras['httpCode'], '503');
      final auth = networkFailureReport(
        failure(type: DioExceptionType.badResponse, status: 403),
      )!;
      expect(auth.category, ErrorCategory.auth);
      final limited = networkFailureReport(
        failure(type: DioExceptionType.badResponse, status: 429),
      )!;
      expect(limited.extras['networkKind'], 'rateLimited');
    });

    test('cancel and quota exhaustion are not reported', () {
      expect(
        networkFailureReport(failure(type: DioExceptionType.cancel)),
        isNull,
      );
      expect(
        networkFailureReport(
          failure(
            type: DioExceptionType.badResponse,
            status: 400,
            data: '{"success":0,"error":"daily limit reached"}',
          ),
        ),
        isNull,
      );
    });

    test('reportNetworkFailure stores once and merges repeats', () async {
      final dir = await Directory.systemTemp.createTemp('net_reports');
      Hive.init(dir.path);
      final box = await Hive.openBox('net_reports_test');
      try {
        final reporter = ErrorReporter()
          ..attach(
            store: ErrorReportStore(box),
            environment: const ErrorEnvironment(),
          );
        reportNetworkFailure(failure(), reporter: reporter);
        reportNetworkFailure(failure(), reporter: reporter);
        reportNetworkFailure(
          failure(type: DioExceptionType.cancel),
          reporter: reporter,
        );
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(reporter.reportCount(), 1);
        expect(reporter.listReports().single.occurrenceCount, 2);
        expect(
          reporter.listReports().single.category,
          ErrorCategory.network,
        );
      } finally {
        await box.close();
        await Hive.close();
        await dir.delete(recursive: true);
      }
    });
  });
}
