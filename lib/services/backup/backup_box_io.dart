// Hive box 的序列化/恢复：dump 成 JSON 安全形式，恢复时整盒替换。

import 'package:hive_ce/hive_ce.dart';

/// Hive box 的序列化与恢复（静态方法，无实例状态）。
class BackupBoxIo {
  BackupBoxIo._();

  static Future<Map<String, dynamic>> dumpBox(
    Box<dynamic> box, {
    Set<String>? skipKeys,
  }) async {
    final Map<String, dynamic> out = <String, dynamic>{};
    for (final Object? key in box.keys) {
      if (key is! String) {
        continue;
      }
      if (skipKeys != null && skipKeys.contains(key)) {
        continue;
      }
      final Object? value = jsonSafe(box.get(key));
      if (identical(value, _unserializable)) {
        // Hive 专有类型进不了 JSON，静默跳过该条（不记日志：值可能是
        // 任意类型，记键名没有诊断价值）。
        continue;
      }
      out[key] = value;
    }
    return out;
  }

  static Future<Map<String, dynamic>> dumpLazyBox(
    LazyBox<dynamic> box,
  ) async {
    final Map<String, dynamic> out = <String, dynamic>{};
    for (final Object? key in box.keys) {
      if (key is! String) {
        continue;
      }
      final Object? value = jsonSafe(await box.get(key));
      if (identical(value, _unserializable)) {
        continue;
      }
      out[key] = value;
    }
    return out;
  }

  static Future<void> restoreBox(
    Box<dynamic> box,
    Map<String, dynamic>? data, {
    Set<String>? skipKeys,
  }) async {
    await box.clear();
    if (data == null) {
      return;
    }
    final Map<String, dynamic> entries = <String, dynamic>{};
    for (final MapEntry<String, dynamic> entry in data.entries) {
      if (skipKeys != null && skipKeys.contains(entry.key)) {
        continue;
      }
      entries[entry.key] = entry.value;
    }
    if (entries.isNotEmpty) {
      await box.putAll(entries);
    }
  }

  static Future<void> restoreLazyBox(
    LazyBox<dynamic> box,
    Map<String, dynamic>? data,
  ) async {
    await box.clear();
    if (data == null) {
      return;
    }
    for (final MapEntry<String, dynamic> entry in data.entries) {
      await box.put(entry.key, entry.value);
    }
  }

  /// 把 Hive 值转成 JSON 安全的形式；碰到 Hive 专有类型
  /// （如自定义对象）返回 [_unserializable]，调用方跳过该条。
  /// Map 的键一律转字符串（JSON 对象键只能是字符串）。
  static Object? jsonSafe(Object? value) {
    if (value == null ||
        value is String ||
        value is num ||
        value is bool) {
      return value;
    }
    if (value is List<dynamic>) {
      final List<Object?> out = <Object?>[];
      for (final Object? element in value) {
        final Object? safe = jsonSafe(element);
        if (!identical(safe, _unserializable)) {
          out.add(safe);
        }
      }
      return out;
    }
    if (value is Map<dynamic, dynamic>) {
      final Map<String, dynamic> out = <String, dynamic>{};
      for (final MapEntry<Object?, Object?> entry in value.entries) {
        final Object? safe = jsonSafe(entry.value);
        if (!identical(safe, _unserializable)) {
          out['${entry.key}'] = safe;
        }
      }
      return out;
    }
    return _unserializable;
  }
}

/// [_unserializable] 是 [BackupBoxIo.jsonSafe] 的哨兵值。
final Object _unserializable = Object();
