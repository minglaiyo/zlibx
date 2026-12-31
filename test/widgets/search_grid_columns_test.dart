import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zlibx/screens/search/widgets/search_skeleton_grid.dart';
import 'package:zlibx/theme/app_layout.dart';

/// 搜索结果骨架网格的列数：与结果网格共用 [BookCard.adaptiveGridDelegate]
/// 按宽度自适应，加载完列数不能跳一下。钉骨架这一头（结果网格灌进测试
/// 成本高得多）。
Future<void> _pump(
  WidgetTester tester, {
  Size surface = const Size(600, 1200),
}) async {
  await tester.binding.setSurfaceSize(surface);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: const SearchSkeletonGrid(),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets('800dp 平板按宽度加列', (tester) async {
    await _pump(tester, surface: const Size(800, 1200));
    final delegate =
        tester.widget<GridView>(find.byType(GridView)).gridDelegate
            as SliverGridDelegateWithFixedCrossAxisCount;
    expect(delegate.crossAxisCount, AppLayout.gridColumns(800));
  });

  testWidgets('360dp 手机排三列（和首页同一档密度）', (tester) async {
    await _pump(tester, surface: const Size(360, 800));
    final delegate =
        tester
            .widget<GridView>(find.byType(GridView))
            .gridDelegate as SliverGridDelegateWithFixedCrossAxisCount;
    expect(delegate.crossAxisCount, 3);
    expect(tester.takeException(), isNull);
  });

  testWidgets('600dp 排四列', (tester) async {
    await _pump(tester);
    final delegate =
        tester
            .widget<GridView>(find.byType(GridView))
            .gridDelegate as SliverGridDelegateWithFixedCrossAxisCount;
    // 600dp：留白 32、内容 536dp，按 112dp 的下限排四列。
    expect(delegate.crossAxisCount, AppLayout.gridColumns(600));
    expect(delegate.crossAxisCount, 4);
    // 骨架和结果卡共用格高：mainAxisExtent 有值 = 走的是那个共用工厂，
    // 而不是本页自己再抄一份 childAspectRatio。
    expect(delegate.mainAxisExtent, isNotNull);
    expect(tester.takeException(), isNull);
  });
}
