import 'package:flutter_test/flutter_test.dart';
import 'package:zlibx/providers/update_provider.dart';
import 'package:zlibx/services/update/update_manifest.dart';

/// 更新校验信息解析(审查 B4,2026-11-20):sha256sums.txt 与
/// apksigner --print-certs 输出的两种格式,小写归一,脏输入返 null。
const _hash = '0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF';
const _hashLower =
    '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';

void main() {
  group('parseSha256Sums', () {
    test('sha256sums 行取首个 64-hex token 并小写归一', () {
      expect(UpdateNotifier.parseSha256Sums('$_hash  zlibx-v1.6.2.apk\n'),
          _hashLower);
    });

    test('空行/脏行跳过,取第一个合法行', () {
      expect(
        UpdateNotifier.parseSha256Sums(
          '\n   \ngarbage line\n$_hash  a.apk\n',
        ),
        _hashLower,
      );
    });

    test('无合法 hash / null:返 null', () {
      expect(UpdateNotifier.parseSha256Sums('nope\n'), isNull);
      expect(UpdateNotifier.parseSha256Sums(null), isNull);
      expect(UpdateNotifier.parseSha256Sums(''), isNull);
    });
  });

  group('parseSignerFingerprint', () {
    test('apksigner 证书行提取 digest 并小写归一', () {
      expect(
        UpdateNotifier.parseSignerFingerprint(
          'Signer #1 certificate SHA-256 digest: $_hash\n'
          'Signer #1 certificate SHA-1 digest: deadbeef\n',
        ),
        _hashLower,
      );
    });

    test('无匹配 / null:返 null', () {
      expect(UpdateNotifier.parseSignerFingerprint('nothing here\n'), isNull);
      expect(UpdateNotifier.parseSignerFingerprint(null), isNull);
    });
  });

  group('pickApkAsset', () {
    test('取第一个 .apk 附件（大小写不敏感），跳过非 APK', () {
      final assets = [
        {'name': 'zlibx-v1.8.0.symbols.zip', 'size': 100},
        {'name': 'zlibx-v1.8.0.APK', 'size': 36000000},
        {'name': 'zlibx-v1.8.0.apk', 'size': 35000000},
      ];
      final picked = UpdateNotifier.pickApkAsset(assets);
      expect(picked?['name'], 'zlibx-v1.8.0.APK');
      expect(picked?['size'], 36000000);
    });

    test('没有 APK / 空 / 非列表：返 null', () {
      expect(
        UpdateNotifier.pickApkAsset([
          {'name': 'sha256sums.txt'},
        ]),
        isNull,
      );
      expect(UpdateNotifier.pickApkAsset([]), isNull);
      expect(UpdateNotifier.pickApkAsset(null), isNull);
      expect(UpdateNotifier.pickApkAsset('not a list'), isNull);
    });
  });

  group('parseSha256SumsFor', () {
    test('按文件名取行，* 标记照认，hash 小写归一', () {
      const sums =
          '$_hashLower  zlibx-v1.7.3.apk\n'
          '$_hash  *zlibx-v1.8.0.apk\n'
          '$_hashLower  other.apk\n';
      expect(
        UpdateNotifier.parseSha256SumsFor(sums, 'zlibx-v1.8.0.apk'),
        _hashLower,
      );
      expect(
        UpdateNotifier.parseSha256SumsFor(sums, 'zlibx-v1.7.3.apk'),
        _hashLower,
      );
    });

    test('找不到 / null：返 null', () {
      expect(
        UpdateNotifier.parseSha256SumsFor('$_hash  a.apk\n', 'b.apk'),
        isNull,
      );
      expect(UpdateNotifier.parseSha256SumsFor(null, 'a.apk'), isNull);
    });
  });

  group('isSafeVersion', () {
    test('正常版本通过：数字核心、预发布、build 号', () {
      for (final v in ['1.7.5', '1.7.5+10705', '1.7.5-beta.1', '1.8.0']) {
        expect(isSafeVersion(v), isTrue, reason: v);
      }
    });

    test('带路径穿越 / 空白 / 过长的 tag 不通过', () {
      for (final v in [
        '9.9.9-../x',
        '../x',
        '1.7.5/x',
        '1.7.5 ',
        '',
        'a' * 33,
      ]) {
        expect(isSafeVersion(v), isFalse, reason: v);
      }
    });
  });

  group('isAllowedApkUrl', () {
    test('本仓库 releases/download 下的 https 地址放行', () {
      expect(
        isAllowedApkUrl(
          'https://github.com/minglaiyo/zlibx/releases/download/v1.7.5/zlibx-v1.7.5.apk',
        ),
        isTrue,
      );
      // GitHub 仓库路径大小写不敏感。
      expect(
        isAllowedApkUrl(
          'https://github.com/Minglaiyo/Zlibx/releases/download/V1.7.5/X.APK',
        ),
        isTrue,
      );
    });

    test('http、非 github、非本仓库、非 download 路径都拒绝', () {
      for (final url in [
        'http://github.com/minglaiyo/zlibx/releases/download/v1.7.5/a.apk',
        'https://evil.com/minglaiyo/zlibx/releases/download/v1.7.5/a.apk',
        'https://github.com/other/zlibx/releases/download/v1.7.5/a.apk',
        'https://github.com/minglaiyo/zlibx/releases',
        'https://github.com/minglaiyo/zlibx/releases/tag/v1.7.5',
        'https://sub.github.com/minglaiyo/zlibx/releases/download/a.apk',
        'https://github.com@evil.com/minglaiyo/zlibx/releases/download/a.apk',
        'not a url',
        '',
      ]) {
        expect(isAllowedApkUrl(url), isFalse, reason: url);
      }
    });
  });
}
