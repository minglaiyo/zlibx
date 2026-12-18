// In-memory breadcrumb ring buffer, ported from the Kotlin rewrite
// (core/errorreport/BreadcrumbBuffer.kt). Single-isolate Dart needs
// no locking; entries are sanitized and truncated on the way in.
import 'dart:collection';

import 'error_report_models.dart';
import 'error_sanitizer.dart';

class BreadcrumbBuffer {
  BreadcrumbBuffer({this.maxSize = defaultMaxSize, int Function()? clock})
    : _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch);

  static const int defaultMaxSize = 60;

  final int maxSize;
  final int Function() _clock;
  final Queue<ErrorBreadcrumb> _items = Queue<ErrorBreadcrumb>();

  void add(String category, String message) {
    final cleanMessage = ErrorSanitizer.sanitize(
      message,
      ErrorSanitizer.maxBreadcrumbLength,
    );
    if (cleanMessage.trim().isEmpty) return;
    var cleanCategory = ErrorSanitizer.sanitize(category, 24);
    if (cleanCategory.trim().isEmpty) cleanCategory = 'event';
    _items.addLast(
      ErrorBreadcrumb(
        timestamp: _clock(),
        category: cleanCategory,
        message: cleanMessage,
      ),
    );
    while (_items.length > maxSize) {
      _items.removeFirst();
    }
  }

  List<ErrorBreadcrumb> snapshot() => List.unmodifiable(_items);

  void clear() => _items.clear();
}
