// 备份要读写的 box 集合 + peekBackup 的只读结果。

import 'package:hive_ce/hive_ce.dart';

import '../hive_service.dart';

/// BackupRestoreService 要读写的 5 个 box。
class BackupBoxes {
  const BackupBoxes({
    required this.settings,
    required this.library,
    required this.auth,
    required this.viewHistory,
    required this.booklistHtml,
  });

  final Box<dynamic> settings;
  final Box<dynamic> library;
  final Box<dynamic> auth;
  final Box<dynamic> viewHistory;
  final LazyBox<dynamic> booklistHtml;

  /// 生产环境入口：各 box 正常已由 HiveService.init 开好，
  /// 没开的在这里补开（恢复入口在设置页，理论上不会走到补开）。
  static Future<BackupBoxes> live() async {
    if (!Hive.isBoxOpen(HiveService.settingsBoxName)) {
      await Hive.openBox<dynamic>(HiveService.settingsBoxName);
    }
    if (!Hive.isBoxOpen(HiveService.libraryBoxName)) {
      await Hive.openBox<dynamic>(HiveService.libraryBoxName);
    }
    if (!Hive.isBoxOpen(HiveService.authBoxName)) {
      await Hive.openBox<dynamic>(HiveService.authBoxName);
    }
    if (!Hive.isBoxOpen(HiveService.viewHistoryBoxName)) {
      await Hive.openBox<dynamic>(HiveService.viewHistoryBoxName);
    }
    if (!Hive.isBoxOpen(HiveService.booklistHtmlBoxName)) {
      await Hive.openLazyBox<dynamic>(HiveService.booklistHtmlBoxName);
    }
    return BackupBoxes(
      settings: Hive.box<dynamic>(HiveService.settingsBoxName),
      library: Hive.box<dynamic>(HiveService.libraryBoxName),
      auth: Hive.box<dynamic>(HiveService.authBoxName),
      viewHistory: Hive.box<dynamic>(HiveService.viewHistoryBoxName),
      booklistHtml:
          Hive.lazyBox<dynamic>(HiveService.booklistHtmlBoxName),
    );
  }
}

/// BackupRestoreService.peekBackup 的结果：只读，不写任何东西。
class BackupInfo {
  const BackupInfo({
    required this.version,
    required this.exportedAt,
    required this.hasSecrets,
  });

  /// 备份的格式版本（当前只认 1）。
  final int version;

  /// 备份的导出时间（manifest 里没有或解析失败时为 null）。
  final DateTime? exportedAt;

  /// 是否带加密的 secrets 信封（带则导入要先问密码）。
  final bool hasSecrets;
}
