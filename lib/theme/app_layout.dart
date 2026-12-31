/// Material 3 的窗口尺寸分档（逻辑像素）。
///
/// 只留应用真正会反应的边界：[medium] 是手机结束、平板开始的地方，
/// [expanded] 是平板宽到可以给页面更宽的左右留白。
abstract final class AppBreakpoints {
  /// 窄于这个宽度算手机；平板栅格从这里开始。
  static const double medium = 600;

  /// 大屏平板 / 桌面窗口：更宽的页面左右留白。
  static const double expanded = 1240;
}

/// 书籍网格共用的响应式规则：全站统一按宽度自适应，手机与平板同一套，
/// 没有开关档位。
///
/// 一切都从当前宽度算（[LayoutBuilder] 的 constraints），所以 7 寸竖屏
/// 平板、平板横屏、折叠屏半开、桌面自由窗口都能得到合理的列数。首页、
/// 最新上架、热门、同类、搜索结果共用同一套列数与间距；卡片种类的不同
/// （纯封面 vs 带书名信息）只体现在一格多高上，见 `BookCard.gridHeightFor`。
abstract final class AppLayout {
  /// 格与格之间的水平间距。
  static const double gridSpacing = 16;

  /// 卡片最窄能到多少，再窄就减一列。手机保持设计上的 3 列
  /// 密度（411dp 宽的屏 ≈ 113dp 一张卡）。
  static const double minCardWidth = 112;

  /// 列数上限，窗口再宽也不让封面缩成邮票。
  static const int maxGridColumns = 8;

  /// 列表 / 详情 / 设置等单列页面的内容最大宽度。宽屏限宽居中，
  /// 避免一行拉满整个平板；手机宽度小于此值，表现不变。
  static const double contentMaxWidth = 840;

  /// 书单详情书架网格列数（内容宽已扣页面左右 padding）：按约
  /// 115dp 一格算列数，与「我的图书馆」书架同一密度，下限 3、封顶 8。
  /// 手机窄屏自然落到 3 列，宽一点的手机/折叠屏按宽度加列。
  static int shelfGridColumns(double contentWidth) =>
      (contentWidth / 115).floor().clamp(3, maxGridColumns).toInt();

  /// 网格（及首页悬浮头部）的左右留白。
  static double pageGutter(double width) {
    if (width >= AppBreakpoints.expanded) return 48;
    if (width >= AppBreakpoints.medium) return 32;
    return 20;
  }

  /// 该排几列。全站书籍网格共用这一个规则——首页的纯封面卡和
  /// 最新上架 / 热门 / 同类 / 搜索结果的带信息卡都是同样的列数与同样的
  /// 16dp 间距，差别只在格子多高：前者按封面比例，后者用
  /// `BookCard.gridHeightFor` 把信息区算进去，所以窄格不会把封面裁成
  /// 一条横带。
  ///
  /// 下限 3 列：360dp 的机器算术上只塞得下 2 张 112dp 的卡，但设计从头
  /// 到尾就是 3 列，不能因为屏幕略窄就自己掉到 2 列。真正需要自适应的是
  /// 宽度富余之后——那里多出来的宽度确实装得下更多列。
  static int gridColumns(double availableWidth) {
    final contentWidth = availableWidth - 2 * pageGutter(availableWidth);
    final fitting =
        ((contentWidth + gridSpacing) / (minCardWidth + gridSpacing)).floor();
    return fitting.clamp(3, maxGridColumns).toInt();
  }

}
