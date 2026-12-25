// Shelf export for the favorites screen: the whole-library text
// list via the system share sheet. Split out of
// favorites_screen.dart — a pure side-effect function, no UI.

import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../models/unified_shelf_item.dart';
import '../../utils/app_snack.dart';
import '../../utils/book_list_text.dart';

/// #101：导出图书馆文本清单（一本书一行：书名、作者、年份），走
/// 系统分享。空图书馆不分享，给个提示。
Future<void> exportShelf(
  BuildContext context,
  List<UnifiedShelfItem> allItems,
) async {
  if (allItems.isEmpty) {
    if (!context.mounted) return;
    showAppSnack(context, AppLocalizations.of(context)!.shelfEmpty);
    return;
  }
  final text = buildBookListText(
    title: AppLocalizations.of(context)!.shelfTitle,
    books: [
      for (final item in allItems)
        (
          title: item.displayBook.title,
          author: item.displayBook.author,
          // z 站书的年份在 tagExtra；Anna/LibGen 没有年份，是 null。
          year: item.displayBook.tagExtra,
        ),
    ],
  );
  try {
    await SharePlus.instance.share(ShareParams(text: text));
  } catch (_) {
    if (!context.mounted) return;
    showAppSnack(context, AppLocalizations.of(context)!.shareFailed);
  }
}
