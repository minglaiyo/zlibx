// 备份 secrets 信封的加密/解密：PBKDF2 + AES-256-GCM（KDF 和加解密在 isolate 里跑）。

import 'dart:convert';
import 'dart:isolate';
import 'dart:math';

import 'package:cryptography/cryptography.dart';

import '../../utils/diagnostics.dart';
import '../../utils/json_utils.dart';
import 'backup_exceptions.dart';

/// secrets 信封的加密/解密（静态方法，无实例状态）。
class BackupCrypto {
  BackupCrypto._();

  /// PBKDF2 轮数（见 backup_restore_service.dart 的类注释）。
  static const int kPbkdf2Iterations = 600000;

  /// 加密 secrets：PBKDF2 派生密钥 + AES-256-GCM，KDF 和加密都放
  /// isolate 里跑（纯 Dart 的 PBKDF2 不便宜，别堵 UI 线程）。
  static Future<Map<String, dynamic>> encryptSecrets(
    String password,
    Map<String, String> secrets,
  ) async {
    final List<int> plaintext = utf8.encode(jsonEncode(secrets));
    final List<int> salt = _randomBytes(16);
    // 盐和 nonce 都在 isolate 外生成：传进 Isolate.run 的闭包只能捕获
    // 可跨 isolate 传递的值（String / List<int>），不能调实例方法。
    final List<int> nonce = _randomBytes(12);
    return Isolate.run(() async {
      final Pbkdf2 pbkdf2 = Pbkdf2(
        macAlgorithm: Hmac.sha256(),
        iterations: kPbkdf2Iterations,
        bits: 256,
      );
      final SecretKey key = await pbkdf2.deriveKeyFromPassword(
        password: password,
        nonce: salt,
      );
      final SecretBox secretBox = await AesGcm.with256bits().encrypt(
        plaintext,
        secretKey: key,
        nonce: nonce,
      );
      return <String, dynamic>{
        'kdf': 'pbkdf2-sha256',
        'iterations': kPbkdf2Iterations,
        'salt': base64Encode(salt),
        'nonce': base64Encode(secretBox.nonce),
        'ciphertext': base64Encode(secretBox.cipherText),
        'mac': base64Encode(secretBox.mac.bytes),
      };
    });
  }

  /// 解密 secrets 信封。密码错（MAC 校验失败）抛
  /// [BackupWrongPasswordException]（isolate 里只返回 null，异常对象
  /// 不跨 isolate 传，方法在这里转抛）；信封本身缺字段或 base64 坏了
  /// 抛 [BackupInvalidFileException]。
  static Future<Map<String, String>> decryptSecrets(
    String password,
    List<int> envelopeBytes,
  ) async {
    final Object? decoded;
    try {
      decoded = await decodeJsonMaybeIsolate(utf8.decode(envelopeBytes));
    } on Object catch (error) {
      logIgnored('backup_secrets_json', error);
      throw const BackupInvalidFileException();
    }
    if (decoded is! Map<String, dynamic>) {
      throw const BackupInvalidFileException();
    }
    if (decoded['kdf'] != 'pbkdf2-sha256') {
      throw const BackupInvalidFileException();
    }
    final Object? iterations = decoded['iterations'];
    if (iterations is! int || iterations <= 0 || iterations > 1000000) {
      throw const BackupInvalidFileException();
    }
    final List<int> salt = _b64(decoded['salt']);
    final List<int> nonce = _b64(decoded['nonce']);
    final List<int> ciphertext = _b64(decoded['ciphertext']);
    final List<int> mac = _b64(decoded['mac']);
    final List<int>? plaintext = await Isolate.run(() async {
      final Pbkdf2 pbkdf2 = Pbkdf2(
        macAlgorithm: Hmac.sha256(),
        iterations: iterations,
        bits: 256,
      );
      final SecretKey key = await pbkdf2.deriveKeyFromPassword(
        password: password,
        nonce: salt,
      );
      final SecretBox secretBox =
          SecretBox(ciphertext, nonce: nonce, mac: Mac(mac));
      try {
        return await AesGcm.with256bits().decrypt(
          secretBox,
          secretKey: key,
        );
      } on SecretBoxAuthenticationError {
        // MAC 对不上 = 密码错（或文件被改过）；在 isolate 里只返回
        // null，异常对象不跨 isolate 传。
        return null;
      }
    });
    if (plaintext == null) {
      throw const BackupWrongPasswordException();
    }
    final Object? secretsJson;
    try {
      secretsJson =
          await decodeJsonMaybeIsolate(utf8.decode(plaintext));
    } on Object catch (error) {
      logIgnored('backup_secrets_plaintext', error);
      throw const BackupInvalidFileException();
    }
    if (secretsJson is! Map<String, dynamic>) {
      throw const BackupInvalidFileException();
    }
    final Map<String, String> out = <String, String>{};
    for (final MapEntry<String, dynamic> entry in secretsJson.entries) {
      if (entry.value is String) {
        out[entry.key] = entry.value as String;
      }
    }
    return out;
  }

  static List<int> _b64(Object? value) {
    if (value is! String) {
      throw const BackupInvalidFileException();
    }
    try {
      return base64Decode(value);
    } on Object catch (error) {
      logIgnored('backup_secrets_b64', error);
      throw const BackupInvalidFileException();
    }
  }

  static List<int> _randomBytes(int length) {
    final Random random = Random.secure();
    return List<int>.generate(length, (_) => random.nextInt(256));
  }
}
