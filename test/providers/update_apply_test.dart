import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive_ce.dart';
import 'package:zlibx/providers/update_provider.dart';
import 'package:zlibx/services/hive_service.dart';

/// _apply 的输入净化（S-5）：走缓存路径驱动 _applyCached，验证脏 tag
/// 与脏 APK 地址进不了 state。不发网络——最近检查时间戳让
/// checkForUpdate 直接用缓存判定。
///
/// 注意：下面用的键名字符串与 UpdateNotifier 里的私有常量同值
///（update_cached_tag / update_cached_body / last_update_check /
/// update_cached_apk_url），私有常量测不到，只能写字面量。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory hiveDir;

  setUpAll(() async {
    hiveDir = await Directory.systemTemp.createTemp('update_apply_hive');
    Hive.init(hiveDir.path);
    await Hive.openBox(HiveService.settingsBoxName);
  });

  tearDownAll(() async {
    await Hive.close();
    await hiveDir.delete(recursive: true);
  });

  setUp(() async {
    final box = HiveService.settingsBox;
    await box.clear();
    await box.put(
      'last_update_check',
      DateTime.now().millisecondsSinceEpoch,
    );
  });

  ProviderContainer container() {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    return c;
  }

  Future<bool> checkWithCache(
    ProviderContainer c,
    String tag, {
    String? apkUrl,
  }) async {
    final box = HiveService.settingsBox;
    await box.put('update_cached_tag', tag);
    await box.put('update_cached_body', '');
    if (apkUrl != null) {
      await box.put('update_cached_apk_url', apkUrl);
    }
    final notifier = c.read(updateProvider.notifier);
    notifier.state = notifier.state.copyWith(currentVersion: '1.7.4');
    return notifier.checkForUpdate();
  }

  test('tag 9.9.9-../x：当作无更新', () async {
    final c = container();
    expect(await checkWithCache(c, 'v9.9.9-../x'), isFalse);
    expect(c.read(updateProvider).hasUpdate, isFalse);
  });

  test('正常 tag 仍判定更新（对照）', () async {
    final c = container();
    expect(await checkWithCache(c, 'v1.8.0'), isTrue);
    final state = c.read(updateProvider);
    expect(state.hasUpdate, isTrue);
    expect(state.latestVersion, '1.8.0');
  });

  test('缓存里的脏 APK 地址进不了 state', () async {
    final c = container();
    await checkWithCache(
      c,
      'v1.8.0',
      apkUrl: 'http://evil.com/zlibx-v1.8.0.apk',
    );
    final state = c.read(updateProvider);
    expect(state.apkUrl, isNull);
    expect(state.hasUpdate, isTrue);
  });

  test('缓存里的合法 APK 地址保留', () async {
    const url =
        'https://github.com/minglaiyo/zlibx/releases/download/v1.8.0/zlibx-v1.8.0.apk';
    final c = container();
    await checkWithCache(c, 'v1.8.0', apkUrl: url);
    expect(c.read(updateProvider).apkUrl, url);
  });
}
