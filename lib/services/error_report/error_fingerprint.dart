// Fingerprint ported from the Kotlin rewrite
// (core/errorreport/ErrorFingerprint.kt): category + source + top
// stack frames (file only, no line numbers, so line drift across
// versions does not split one bug into many reports), SHA-256.
import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'error_report_models.dart';

class ErrorFingerprint {
  ErrorFingerprint._();

  static const int _maxFrames = 6;
  static final _digitRe = RegExp(r'\d+');
  static final _spaceRe = RegExp(r'\s+');
  // Dart frame: `#0 Foo.bar (package:zlibx/services/foo.dart:123:45)`
  static final _frameRe = RegExp(r'#\d+\s+(\S+)\s+\(([^:)]+)');

  static String compute({
    required ErrorCategory category,
    required String source,
    Object? error,
    StackTrace? stack,
    required String message,
  }) {
    final frames = _topFrames(stack);
    final body = frames.isNotEmpty
        ? '${error?.runtimeType ?? 'Error'}|$frames'
        : _normalize(message).take(240);
    final src = source.length > 120 ? source.substring(0, 120) : source;
    return sha256
        .convert(utf8.encode('${category.name}|$src|$body'))
        .toString();
  }

  static String _topFrames(StackTrace? stack) {
    if (stack == null) return '';
    final out = <String>[];
    for (final line in stack.toString().split('\n')) {
      final match = _frameRe.firstMatch(line.trim());
      if (match == null) continue;
      out.add('${match.group(2)}.${match.group(1)}');
      if (out.length >= _maxFrames) break;
    }
    return out.join('|');
  }

  static String _normalize(String text) =>
      text.replaceAll(_digitRe, '#').replaceAll(_spaceRe, ' ').trim();
}

extension on String {
  String take(int n) => length <= n ? this : substring(0, n);
}
