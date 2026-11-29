// 备份/恢复错误的异常类（BackupRestoreService 的错误类型）。

/// 备份/恢复错误的基类。
class BackupException implements Exception {
  const BackupException(this.message);

  final String message;

  @override
  String toString() => 'BackupException: $message';
}

/// 不是备份文件：zip 解不开、没有 manifest、格式标识不对、结构坏了。
class BackupInvalidFileException extends BackupException {
  const BackupInvalidFileException()
      : super('not a valid zlibx backup file');
}

/// 备份的格式版本高于当前支持的版本。
class BackupUnsupportedVersionException extends BackupException {
  const BackupUnsupportedVersionException(this.version)
      : super('unsupported backup version: $version');

  final int version;
}

/// 密码错（secrets 信封的 MAC 校验失败）。此时什么都没写。
class BackupWrongPasswordException extends BackupException {
  const BackupWrongPasswordException() : super('wrong backup password');
}

/// 备份带敏感字段，但调用方没给密码（或给了空密码）。
class BackupPasswordRequiredException extends BackupException {
  const BackupPasswordRequiredException()
      : super('backup contains secrets but no password was given');
}

/// 备份文件超过 BackupRestoreService.kBackupMaxBytes。
class BackupTooLargeException extends BackupException {
  const BackupTooLargeException() : super('backup file is too large');
}
