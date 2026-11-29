// 敏感字段的读写口：默认走 SecureStorage + Anna key，测试可注入内存实现。

import '../external_download.dart';
import '../secure_storage.dart';

/// 敏感字段的读写口。默认走 SecureStorage（登录会话）+
/// readAnnasDonationKey/saveAnnasDonationKey（Anna key，含旧 Hive
/// 键迁移）；测试时注入内存实现，免得碰平台 channel。
abstract class SecretStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class SecureSecretStore implements SecretStore {
  @override
  Future<String?> read(String key) async {
    if (key == annasDonationKeySecureKey) {
      final String value = await readAnnasDonationKey();
      return value.isEmpty ? null : value;
    }
    return SecureStorage.read(key);
  }

  @override
  Future<void> write(String key, String value) async {
    if (key == annasDonationKeySecureKey) {
      await saveAnnasDonationKey(value);
      return;
    }
    await SecureStorage.write(key, value);
  }

  @override
  Future<void> delete(String key) async {
    if (key == annasDonationKeySecureKey) {
      // 空值即删除（saveAnnasDonationKey 的约定）。
      await saveAnnasDonationKey('');
      return;
    }
    await SecureStorage.delete(key);
  }
}
