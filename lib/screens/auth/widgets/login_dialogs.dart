// Login dialogs: the line-failure dialog and the Cookie import
// dialog. Both are self-contained dialogs for the login screen.
// Neither navigates: the line dialog chains into the domain
// selection dialog, and the Cookie dialog returns whether the
// import succeeded so the screen can navigate itself.

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../../providers/auth_provider.dart';
import '../../../providers/domain_provider.dart';
import '../../../services/cookie_import.dart';
import '../../../widgets/domain_selector.dart';
import '../../../widgets/mirror_trust_dialog.dart';

/// 线路失败弹窗：确认「切换线路」后接线路选择弹窗。await 链式
/// 写法让 use_build_context_synchronously 能看到 mounted 守卫
///（.then 回调里的 context 使用分析器不认）。
Future<void> showLineFailureDialog(
  BuildContext context, {
  required bool cfBlocked,
}) async {
  final l10n = AppLocalizations.of(context)!;
  await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(l10n.lineUnavailable),
      content: Text(
        cfBlocked ? l10n.loginLineBlockedCf : l10n.loginLineConnectFailed,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: Text(l10n.close),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: Text(l10n.switchLine),
        ),
      ],
    ),
  );
  if (!context.mounted) return;
  unawaited(
    showDialog(
      context: context,
      builder: (_) => const DomainSelectionDialog(),
    ),
  );
}

/// Cookie 导入（计划第 3 项）：邮箱密码登录被拒的账号，用浏览器
/// Cookie 还能正常调接口。粘贴三种格式都认（JSON、cookies.txt、
/// 原始 Cookie 头），只取 remix_userid / remix_userkey，不存密码。
/// 失败留在弹窗里显示原因，改好粘贴内容可直接重试，不用重开。
/// 返回导入是否成功；屏幕拿到 true 后自己调登录后导航。
Future<bool> showCookieImportDialog(
  BuildContext context,
  WidgetRef ref,
) async {
  final l10n = AppLocalizations.of(context)!;
  final controller = TextEditingController();
  String? error;
  bool importing = false;
  final result = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (dialogContext, setDialogState) {
        Future<void> doImport() async {
          if (controller.text.trim().isEmpty) {
            setDialogState(() => error = l10n.cookieImportUnrecognized);
            return;
          }
          // 社区线路同样会看到这份凭证：和密码登录一样的每 host
          // 一次确认，内置线路直接过。
          final currentDomain = ref.read(domainProvider);
          final trusted = await confirmMirrorTrust(
            dialogContext,
            currentDomain,
            builtIn: ref.read(domainListProvider).contains(currentDomain),
          );
          if (!trusted || !dialogContext.mounted) return;
          setDialogState(() {
            importing = true;
            error = null;
          });
          try {
            final ok = await ref
                .read(authProvider.notifier)
                .loginWithCookie(controller.text);
            if (!dialogContext.mounted) return;
            if (ok) {
              Navigator.pop(dialogContext, true);
              return;
            }
            setDialogState(() {
              importing = false;
              error = l10n.cookieImportExpired;
            });
          } on CookieImportException catch (e) {
            if (!dialogContext.mounted) return;
            setDialogState(() {
              importing = false;
              error = switch (e.kind) {
                CookieImportError.missingUserId =>
                  l10n.cookieImportMissingUserId,
                CookieImportError.missingUserKey =>
                  l10n.cookieImportMissingUserKey,
                CookieImportError.unrecognized =>
                  l10n.cookieImportUnrecognized,
              };
            });
          }
        }

        final cs = Theme.of(dialogContext).colorScheme;
        return AlertDialog(
          title: Text(l10n.cookieImport),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.cookieImportHint,
                  style: Theme.of(dialogContext).textTheme.bodySmall,
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: controller,
                  minLines: 5,
                  maxLines: 10,
                  decoration: InputDecoration(
                    hintText: l10n.cookieImportPasteHint,
                    border: const OutlineInputBorder(),
                  ),
                ),
                if (error != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    error!,
                    style: TextStyle(color: cs.error),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: importing
                  ? null
                  : () => Navigator.pop(dialogContext),
              child: Text(l10n.cancel),
            ),
            FilledButton(
              onPressed: importing ? null : doImport,
              child: importing
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(l10n.cookieImport),
            ),
          ],
        );
      },
    ),
  );
  controller.dispose();
  return result ?? false;
}
