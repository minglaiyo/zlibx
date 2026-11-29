// Mutation scope (split out of booklists_controller.dart): the
// tab/query/order/account snapshot a mutation captures at start, used
// to decide whether an optimistic update still belongs to the page
// on screen.
import 'booklists_state.dart';

/// 发起 mutation 时的页面上下文（审查3 P2-3）。tab/query/order/
/// account 任一变化都会伴随一次 loadFirst（generation 前移），所以
/// 回滚用 generation 相等即可判定"页面还是我乐观更新过的那页"；
/// 成功侧的合并刻意不绑 generation（刷新吞掉合法写入是审查点名的
/// 反模式），只比上下文元组。缓存失效同样不吃上下文——服务器确实
/// 变了，用发起时的 account 分区精确失效。
class BooklistsScope {
  const BooklistsScope({
    required this.tab,
    required this.query,
    required this.order,
    required this.accountId,
  });

  final BooklistTab tab;
  final String query;
  final String order;
  final String? accountId;

  /// True when the page on screen is still the page this scope was
  /// captured from. [accountIdFor] is the controller's account
  /// partition: the account that owns the current tab's lists now.
  bool isCurrent(
    BooklistsState state,
    String? Function(BooklistTab tab) accountIdFor,
  ) =>
      state.tab == tab &&
      state.query == query &&
      state.order == order &&
      accountIdFor(state.tab) == accountId;
}
