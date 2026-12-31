import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zlibx/l10n/generated/app_localizations.dart';
import 'package:zlibx/models/display_book.dart';
import 'package:zlibx/providers/feed_controller.dart';
import 'package:zlibx/screens/home/widgets/home_book_grid.dart';
import 'package:zlibx/theme/app_layout.dart';
import 'package:zlibx/widgets/book_card.dart';

/// 自适应网格：列数公式（纯函数）+ 首页网格真的按公式排（widget）。
/// 全站统一按宽度自适应，手机与平板同一套规则，没有开关档位：
/// 列数、留白、间距都问 [AppLayout]，只有格高按卡片种类分开。

List<DisplayBook> _books(int n) => [
  for (var i = 1; i <= n; i++)
    DisplayBook(
      id: 'layout-$i',
      title: 'Synthetic Grid $i',
      author: 'Author $i',
      tag: 'EPUB',
      tagExtra: '2022',
      meta: '1.02 MB',
      source: BookSource.zlibrary,
      cover: 'https://example.invalid/covers/$i.jpg',
    ),
];

/// 渲染首页网格并回它实际用的列数。
Future<int> _pumpGrid(
  WidgetTester tester, {
  required Size surface,
  int count = 6,
}) async {
  await tester.binding.setSurfaceSize(surface);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child!,
        ),
        home: Scaffold(
          body: HomeBookGrid(
            feed: FeedState(books: _books(count), hasMore: false),
            topPadding: 200,
            scrollController: ScrollController(),
            onRefresh: () async {},
            onLoadMore: () {},
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 200));
  final delegate =
      tester
          .widget<GridView>(find.byType(GridView))
          .gridDelegate as SliverGridDelegateWithFixedCrossAxisCount;
  return delegate.crossAxisCount;
}

/// 渲染一屏"带书名信息"的网格卡（最新上架 / 热门 / 同类 / 搜索结果共用
/// 的那种），用的就是那些页面自适应档的那个委托。首页之外的那几页没有
/// 独立的列数规则了，所以这里验的就是它们真实的排布。
Future<SliverGridDelegateWithFixedCrossAxisCount> _pumpFullCardGrid(
  WidgetTester tester, {
  required Size surface,
  bool searchResult = false,
  double? textScaler,
}) async {
  await tester.binding.setSurfaceSize(surface);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          disableAnimations: true,
          textScaler: textScaler == null
              ? null
              : TextScaler.linear(textScaler),
        ),
        child: child!,
      ),
      home: Scaffold(
        body: LayoutBuilder(
          builder: (context, constraints) {
            final delegate = BookCard.adaptiveGridDelegate(
              context,
              constraints.maxWidth,
            );
            return GridView.builder(
              padding: EdgeInsets.all(
                AppLayout.pageGutter(constraints.maxWidth),
              ),
              gridDelegate: delegate,
              itemCount: 6,
              itemBuilder: (context, index) => BookCard(
                book: _books(6)[index],
                searchResult: searchResult,
              ),
            );
          },
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 200));
  return tester
      .widget<GridView>(find.byType(GridView))
      .gridDelegate as SliverGridDelegateWithFixedCrossAxisCount;
}

void main() {
  group('AppLayout.gridColumns（全站唯一一条列数规则）', () {
    test('手机上恒为三列', () {
      // 360dp 的机器算术上只塞得下 2 张 112dp 的卡，但设计上手机就是
      // 三列，下限钉死在 3。
      expect(AppLayout.gridColumns(360), 3);
      expect(AppLayout.gridColumns(411), 3);
      expect(AppLayout.gridColumns(500), 3);
    });

    test('宽度真够三张 112dp 卡以上才加到四列', () {
      // 留白 20 时内容宽 496dp（窗口 536dp）刚好排下四列。
      expect(AppLayout.gridColumns(535), 3);
      expect(AppLayout.gridColumns(536), 4);
      expect(AppLayout.gridColumns(600), 4);
    });

    test('平板与桌面按宽度加列，封顶八列', () {
      // 840dp：内容 776dp，六列。
      expect(AppLayout.gridColumns(840), 6);
      // 1000dp：内容 936dp，七列。
      expect(AppLayout.gridColumns(1000), 7);
      // 1280dp：留白变宽后仍能排九列，但封顶在八。
      expect(AppLayout.gridColumns(1280), 8);
      expect(AppLayout.gridColumns(2400), 8);
    });
  });

  group('AppLayout.shelfGridColumns（书单详情书架）', () {
    test('手机按宽度算，下限三列', () {
      expect(AppLayout.shelfGridColumns(328), 3); // 360 - 32，下限
      expect(AppLayout.shelfGridColumns(379), 3); // 411 - 32 padding
      expect(AppLayout.shelfGridColumns(468), 4); // 500 宽手机已加列
      expect(AppLayout.shelfGridColumns(567), 4);
    });

    test('平板按约 115dp 一格加列，封顶八列', () {
      expect(AppLayout.shelfGridColumns(568), 4); // 600 窗口
      expect(AppLayout.shelfGridColumns(768), 6); // 800 窗口
      expect(AppLayout.shelfGridColumns(968), 8); // 1000 窗口
      expect(AppLayout.shelfGridColumns(2000), 8);
    });
  });

  test('页面左右留白随尺寸分档变宽', () {
    expect(AppLayout.pageGutter(400), 20);
    expect(AppLayout.pageGutter(600), 32);
    expect(AppLayout.pageGutter(1239), 32);
    expect(AppLayout.pageGutter(1240), 48);
  });

  group('首页网格按宽度自适应', () {
    testWidgets('360dp 手机：三列，卡片不溢出', (tester) async {
      final columns = await _pumpGrid(
        tester,
        surface: const Size(360, 800),
      );
      expect(columns, 3);
      expect(find.byType(BookCard), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('900dp 平板：六列（issue #130）', (tester) async {
      final columns = await _pumpGrid(
        tester,
        surface: const Size(900, 1600),
      );
      expect(columns, 6);
      expect(tester.takeException(), isNull);
    });
  });

  group('带书名信息的网格卡也走同一条规则', () {
    // 信息区再怎么改版也不会低过 100dp：两行书名 34 + 分类行 14 +
    // 作者行 15 + 大小行 14 + 上下内边距 24 ≈ 101。这个下限写在测试里
    // 而不是抄 [BookCard] 的那个数——它钉的是"封面必须拿到 0.7 比例之外
    // 还剩整块信息区"，格子按老的 childAspectRatio（0.60/0.65）排时
    // 三列密度下封面被压成一条横带，这条就红。
    const minInfoHeight = 100.0;

    testWidgets('360dp：三列，且封面没被压成一条横带', (tester) async {
      final delegate = await _pumpFullCardGrid(
        tester,
        surface: const Size(360, 800),
      );
      expect(delegate.crossAxisCount, 3);
      expect(delegate.crossAxisSpacing, AppLayout.gridSpacing);
      final cellWidth =
          (360 -
              2 * AppLayout.pageGutter(360) -
              AppLayout.gridSpacing * 2) /
          3;
      expect(
        delegate.mainAxisExtent,
        greaterThanOrEqualTo(cellWidth / 0.7 + minInfoHeight),
        reason:
            '三列密度（格宽 ${cellWidth.toStringAsFixed(1)}dp）下'
            '一格只有 ${(delegate.mainAxisExtent ?? 0).toStringAsFixed(1)}dp 高',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('411dp 搜索结果卡：同样三列，不溢出', (tester) async {
      final delegate = await _pumpFullCardGrid(
        tester,
        surface: const Size(411, 900),
        searchResult: true,
      );
      expect(delegate.crossAxisCount, 3);
      expect(tester.takeException(), isNull);
    });

    testWidgets('系统字号放大时格子跟着长高', (tester) async {
      // 信息区是格子里唯一按内容定高的一块，它随字号缩放；把
      // gridHeightFor 里的缩放拿掉（当成 1 倍算），这条就红。
      final normal = await _pumpFullCardGrid(
        tester,
        surface: const Size(411, 900),
      );
      final big = await _pumpFullCardGrid(
        tester,
        surface: const Size(411, 900),
        textScaler: 1.5,
      );
      expect(
        big.mainAxisExtent!,
        greaterThan(normal.mainAxisExtent!),
      );
      expect(tester.takeException(), isNull);
    });
  });
}
