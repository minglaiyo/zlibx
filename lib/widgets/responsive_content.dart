import 'package:material_ui/material_ui.dart';

import '../theme/app_layout.dart';

/// 单列页面（列表 / 详情 / 设置）的宽屏限宽居中。
///
/// 内容宽封顶 [AppLayout.contentMaxWidth]，平板上不再一行拉满；
/// 手机宽度小于封顶值，约束不生效，表现与旧版一致。
class ResponsiveContent extends StatelessWidget {
  const ResponsiveContent({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          maxWidth: AppLayout.contentMaxWidth,
        ),
        child: child,
      ),
    );
  }
}
