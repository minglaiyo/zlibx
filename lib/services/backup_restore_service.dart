import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../utils/diagnostics.dart';
import '../utils/json_utils.dart';
import 'backup/backup_box_io.dart';
import 'backup/backup_boxes.dart';
import 'backup/backup_crypto.dart';
import 'backup/backup_exceptions.dart';
import 'backup/secret_store.dart';
import 'external_download.dart';
import 'hive_service.dart';

export 'backup/backup_boxes.dart';
export 'backup/backup_exceptions.dart';
export 'backup/secret_store.dart';

/// 完整备份与恢复（计划一第 17 项）。
///
/// 导出：5 个 Hive box 全量序列化成带格式版本号的 JSON，打一个 zip；
/// 敏感字段（登录会话 5 个 key + Anna 捐赠 key）单独放进一个用用户密码
/// 加密的信封文件，绝不明文进包。进行中的下载只存在内存和 `.part`
/// sidecar 里，不在任何 box 里，所以天然不在备份里；书本身在公共
/// `Download/zlibx/` 里，也不备份。
///
/// 导入：先校验 zip、格式、版本，再解密（密码错了在写任何东西之前就
/// 报错，不做部分恢复），最后把各 box 整盒替换、敏感字段按备份里的状态
/// 恢复。恢复完必须重启应用（内存里的 provider 还拿着旧状态）。
///
/// 格式（zip 内）：
/// * `backup.json`：`{"format": "zlibx-backup", "version": 1,
///   "exportedAt": "ISO 8601 UTC", "boxes": {"settings": {...},
///   "library": {...}, "auth": {...}, "view_history": {...},
///   "booklist_html": {...}}}`。
/// * `secrets.json.enc`（仅当导出时存在敏感字段）：JSON 信封
///   `{"kdf": "pbkdf2-sha256", "iterations": 100000, "salt": "base64",
///   "nonce": "base64", "ciphertext": "base64", "mac": "base64"}`，
///   明文是 `{"remix_userid": "...", ...}` 的 JSON。
///   密钥 = PBKDF2-HMAC-SHA256（100000 轮，256 位），密文 = AES-256-GCM。
///   100000 轮是纯 Dart 回退时的速度与离线文件威胁模型之间的折中
///   （main 里接了 cryptography_flutter 后走原生 javax.crypto，会快得多）；
///   老版本备份的迁移口子在 [_readManifest] 的 version switch 里。
class BackupRestoreService {
  BackupRestoreService({SecretStore? secretStore, BackupBoxes? boxes})
      : _secrets = secretStore ?? SecureSecretStore(),
        _boxes = boxes;

  final SecretStore _secrets;
  final BackupBoxes? _boxes;

  /// 备份格式标识，写进 `backup.json` 的 `format` 字段。
  static const String kBackupFormat = 'zlibx-backup';

  /// 当前备份格式版本。导入时只认这个版本；高于它的拒绝，低于它的
  /// 走 [_readManifest] 里的迁移分支（现在只有 v1）。
  static const int kBackupFormatVersion = 1;

  /// 导入时接受的备份文件上限。书单缓存 20 MB + 各 box 的量级，
  /// 64 MB 绰绰有余；超了直接拒绝，免得解 zip 时把内存撑爆。
  static const int kBackupMaxBytes = 64 * 1024 * 1024;

  static const String _manifestFileName = 'backup.json';
  static const String _secretsFileName = 'secrets.json.enc';

  /// 敏感字段的 SecureStorage 键（键名出处见 auth_storage.dart 的
  /// `_keyUserId` 等私有常量和 external_download.dart 的
  /// `annasDonationKeySecureKey`）。密码永不落盘，不在这里出现。
  static const List<String> secretKeys = <String>[
    'remix_userid',
    'remix_userkey',
    'user_email',
    'user_name',
    'saved_accounts',
    annasDonationKeySecureKey,
  ];

  /// auth box 里与敏感字段同源的旧键：恢复时如果备份带了 secrets
  /// 信封，这些键一律跳过（信封里的才是最新状态；旧明文密码和已下线
  /// 的后端栈孤儿键更不能留）。键名出处见 auth_storage.dart。
  static const Set<String> _authBoxSecretKeys = <String>{
    'remix_userid',
    'remix_userkey',
    'user_email',
    'user_name',
    'saved_accounts',
    'user_password',
    'backend_jwt',
    'backend_user_id',
    'backend_unionid',
    'backend_last_authorized_at',
    'backend_role',
    'backend_device_id',
  };

  /// settings box 里的旧 Anna key 明文键：导出时剥离、导入时跳过，
  /// 真值只走 secrets 信封（readAnnasDonationKey 读时已做迁移）。
  static const String _legacyAnnasKey = 'annasDonationKey';

  Future<BackupBoxes> get _resolvedBoxes async =>
      _boxes ?? BackupBoxes.live();

  /// 是否存有任何敏感字段（登录会话或 Anna key）。有则导出必须设密码。
  Future<bool> hasSecrets() async {
    for (final String key in secretKeys) {
      final String? value = await _secrets.read(key);
      if (value != null && value.isNotEmpty) {
        return true;
      }
    }
    return false;
  }

  /// 导出备份，返回 zip 字节。调用方写临时文件后走系统分享。
  ///
  /// [password] 只在存在敏感字段时必填（缺了抛
  /// [BackupPasswordRequiredException]）；没有敏感字段时传了也忽略，
  /// 包里不会多出 secrets 文件。
  Future<Uint8List> exportBackup({String? password}) async {
    final BackupBoxes boxes = await _resolvedBoxes;
    final Map<String, String> secrets = await _readSecrets();
    if (secrets.isNotEmpty && (password == null || password.isEmpty)) {
      throw const BackupPasswordRequiredException();
    }

    final Map<String, dynamic> manifest = <String, dynamic>{
      'format': kBackupFormat,
      'version': kBackupFormatVersion,
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'boxes': <String, dynamic>{
        HiveService.settingsBoxName:
            await BackupBoxIo.dumpBox(
              boxes.settings,
              skipKeys: <String>{_legacyAnnasKey},
            ),
        HiveService.libraryBoxName: await BackupBoxIo.dumpBox(boxes.library),
        HiveService.authBoxName: await BackupBoxIo.dumpBox(boxes.auth),
        HiveService.viewHistoryBoxName:
            await BackupBoxIo.dumpBox(boxes.viewHistory),
        HiveService.booklistHtmlBoxName:
            await BackupBoxIo.dumpLazyBox(boxes.booklistHtml),
      },
    };

    final Archive archive = Archive();
    final List<int> manifestBytes =
        utf8.encode(jsonEncode(manifest));
    archive.addFile(
      ArchiveFile(_manifestFileName, manifestBytes.length, manifestBytes),
    );
    if (secrets.isNotEmpty) {
      final Map<String, dynamic> envelope =
          await BackupCrypto.encryptSecrets(password!, secrets);
      final List<int> envelopeBytes =
          utf8.encode(jsonEncode(envelope));
      archive.addFile(
        ArchiveFile(_secretsFileName, envelopeBytes.length, envelopeBytes),
      );
    }
    return Uint8List.fromList(ZipEncoder().encode(archive));
  }

  /// 只看不写：校验 zip、格式、版本，汇报是否带 secrets 信封。
  /// 导入前用它决定要不要先问用户要密码。
  Future<BackupInfo> peekBackup(Uint8List bytes) async {
    final Archive archive = _decodeZip(bytes);
    final Map<String, dynamic> manifest = await _readManifest(archive);
    final DateTime? exportedAt = _parseExportedAt(manifest['exportedAt']);
    return BackupInfo(
      version: manifest['version'] as int,
      exportedAt: exportedAt,
      hasSecrets: archive.findFile(_secretsFileName) != null,
    );
  }

  /// 导入备份：校验 → 解密 → 写回各 box 与敏感字段。
  ///
  /// 密码只在备份带 secrets 信封时必填；密码错了抛
  /// [BackupWrongPasswordException]，且此时一个字节都没写。其他
  /// 校验失败抛 [BackupInvalidFileException] /
  /// [BackupUnsupportedVersionException] / [BackupTooLargeException]。
  /// 写回是整盒替换（clear + putAll）；备份没带 secrets 信封时，
  /// 本机的敏感字段原样不动。
  Future<void> importBackup(Uint8List bytes, {String? password}) async {
    final Archive archive = _decodeZip(bytes);
    final Map<String, dynamic> manifest = await _readManifest(archive);
    final Map<String, Map<String, dynamic>> boxData =
        _readBoxData(manifest);

    // 先解密（失败就停在这里，什么都不写），再写回。
    Map<String, String>? secrets;
    final ArchiveFile? secretsFile = archive.findFile(_secretsFileName);
    if (secretsFile != null) {
      if (password == null || password.isEmpty) {
        throw const BackupPasswordRequiredException();
      }
      secrets = await BackupCrypto.decryptSecrets(
        password,
        _fileBytes(secretsFile),
      );
    }

    final BackupBoxes boxes = await _resolvedBoxes;
    await BackupBoxIo.restoreBox(
      boxes.settings,
      boxData[HiveService.settingsBoxName],
      skipKeys: <String>{_legacyAnnasKey},
    );
    await BackupBoxIo.restoreBox(
      boxes.library,
      boxData[HiveService.libraryBoxName],
    );
    await BackupBoxIo.restoreBox(
      boxes.auth,
      boxData[HiveService.authBoxName],
      skipKeys: secrets == null ? null : _authBoxSecretKeys,
    );
    await BackupBoxIo.restoreBox(
      boxes.viewHistory,
      boxData[HiveService.viewHistoryBoxName],
    );
    await BackupBoxIo.restoreLazyBox(
      boxes.booklistHtml,
      boxData[HiveService.booklistHtmlBoxName],
    );

    if (secrets != null) {
      await _writeSecrets(secrets);
    }
  }

  Archive _decodeZip(Uint8List bytes) {
    if (bytes.length > kBackupMaxBytes) {
      throw const BackupTooLargeException();
    }
    try {
      return ZipDecoder().decodeBytes(bytes);
    } on Object catch (error) {
      logIgnored('backup_decode_zip', error);
      throw const BackupInvalidFileException();
    }
  }

  /// 读并校验 manifest：格式标识、版本号（迁移口子）、boxes 结构。
  /// 返回的 manifest 是解码后的 JSON 对象。
  Future<Map<String, dynamic>> _readManifest(Archive archive) async {
    final ArchiveFile? manifestFile = archive.findFile(_manifestFileName);
    if (manifestFile == null) {
      throw const BackupInvalidFileException();
    }
    final Object? decoded;
    try {
      decoded = await decodeJsonMaybeIsolate(
        utf8.decode(_fileBytes(manifestFile)),
      );
    } on Object catch (error) {
      logIgnored('backup_manifest_json', error);
      throw const BackupInvalidFileException();
    }
    if (decoded is! Map<String, dynamic>) {
      throw const BackupInvalidFileException();
    }
    if (decoded['format'] != kBackupFormat) {
      throw const BackupInvalidFileException();
    }
    final Object? version = decoded['version'];
    if (version is! int) {
      throw const BackupInvalidFileException();
    }
    // 迁移口子：以后出 v2 时在这里把旧 manifest 就地升到当前版，
    // 再往下走同一套恢复流程；现在只有 v1。
    switch (version) {
      case kBackupFormatVersion:
        break;
      case < kBackupFormatVersion:
        throw const BackupInvalidFileException();
      default:
        throw BackupUnsupportedVersionException(version);
    }
    if (decoded['boxes'] is! Map<String, dynamic>) {
      throw const BackupInvalidFileException();
    }
    return decoded;
  }

  Map<String, Map<String, dynamic>> _readBoxData(
    Map<String, dynamic> manifest,
  ) {
    final Map<String, dynamic> raw =
        manifest['boxes'] as Map<String, dynamic>;
    final Map<String, Map<String, dynamic>> out =
        <String, Map<String, dynamic>>{};
    for (final MapEntry<String, dynamic> entry in raw.entries) {
      if (entry.value is! Map<String, dynamic>) {
        throw const BackupInvalidFileException();
      }
      out[entry.key] = entry.value as Map<String, dynamic>;
    }
    return out;
  }

  DateTime? _parseExportedAt(Object? value) {
    if (value is! String) {
      return null;
    }
    return DateTime.tryParse(value);
  }

  List<int> _fileBytes(ArchiveFile file) {
    return file.content;
  }

  Future<Map<String, String>> _readSecrets() async {
    final Map<String, String> out = <String, String>{};
    for (final String key in secretKeys) {
      final String? value = await _secrets.read(key);
      if (value != null && value.isNotEmpty) {
        out[key] = value;
      }
    }
    return out;
  }

  /// 写回敏感字段：备份里有的写，备份里没有的删（备份即导出时的完整
  /// 状态）。只在备份带 secrets 信封时调用。
  Future<void> _writeSecrets(Map<String, String> secrets) async {
    for (final String key in secretKeys) {
      final String? value = secrets[key];
      if (value == null) {
        await _secrets.delete(key);
      } else {
        await _secrets.write(key, value);
      }
    }
  }
}
