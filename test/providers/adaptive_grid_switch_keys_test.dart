import 'package:flutter_test/flutter_test.dart';
import 'package:zlibx/theme/app_layout.dart';

/// 原"书籍网格自适应列数"开关已删除：全站网格统一按宽度自适应，
/// 手机与平板同一套规则，老 Hive 键（adaptiveGridColumns 等）不再
/// 读取、留着无害。列数公式的完整钉法在
/// `test/widgets/app_layout_test.dart`，这里只留一条防回归：
/// 手机宽度也走自适应档，不再有固定两列那一档。
void main() {
  test('手机与平板都按宽度算列数，没有开关档位', () {
    expect(AppLayout.gridColumns(360), 3);
    expect(AppLayout.gridColumns(411), 3);
    expect(AppLayout.gridColumns(800), 5);
  });
}
