// Single-book actions for the favorites shelf: the bottom sheet
// and the quick-open file logic. Split out of
// favorites_screen.dart — the sheet only presents and returns the
// chosen action; the screen dispatches on the result.

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:open_filex/open_filex.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../../models/unified_shelf_item.dart';
import '../../../providers/download_provider.dart';
import '../../../services/media_store.dart';
import '../../../utils/error_text.dart';

/// The single-book bottom sheet: shows the title and the available
/// actions, returns the chosen one ('quick' / 'category' /
/// 'unsaveLocal' / 'detail'), or null when dismissed. The sheet
/// waits for its exit animation (sheetRoute.completed) before
/// returning, exactly as the screen did before the split.
Future<String?> showSingleBookActions(
  BuildContext context,
  UnifiedShelfItem item,
  DownloadTask? local,
) async {
  unawaited(HapticFeedback.mediumImpact());
  final l = AppLocalizations.of(context)!;
  ModalRoute<dynamic>? sheetRoute;
  final action = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) {
      sheetRoute = ModalRoute.of(sheetContext);
      return SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(
                item.displayBook.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            ListTile(
              leading: const Icon(Icons.menu_book_rounded),
              title: Text(local != null ? l.openFile : l.shelfViewDetails),
              onTap: () => Navigator.pop(sheetContext, 'quick'),
            ),
            ListTile(
              leading: const Icon(Icons.label_outline_rounded),
              title: Text(l.shelfAddToCategory),
              onTap: () => Navigator.pop(sheetContext, 'category'),
            ),
            // 本地收藏条目（外部源）：删除动作不是取消站内收藏，
            // 是把它从本地收藏里移出。
            if (item.source == ShelfSource.local)
              ListTile(
                leading: const Icon(Icons.bookmark_remove_outlined),
                title: Text(l.removeFromLocalCollection),
                onTap: () => Navigator.pop(sheetContext, 'unsaveLocal'),
              ),
            ListTile(
              leading: const Icon(Icons.info_outline_rounded),
              title: Text(l.shelfViewDetails),
              onTap: () => Navigator.pop(sheetContext, 'detail'),
            ),
          ],
        ),
      );
    },
  );
  await sheetRoute?.completed;
  return action;
}

/// Quick-open a downloaded book: MediaStore existence check, then
/// content-URI open via the platform channel or OpenFilex. Returns
/// true when there is no local file and the screen should open the
/// detail page instead; messages go through [onMessage] (the screen
/// passes a mounted-guarded callback).
Future<bool> quickOpenBook(
  WidgetRef ref,
  AppLocalizations l,
  UnifiedShelfItem item,
  DownloadTask? local, {
  required void Function(String) onMessage,
}) async {
  if (local?.filePath != null) {
    try {
      // MediaStoreFiles.exists understands both plain paths and the
      // content:// URIs of MediaStore-published downloads; File.exists
      // returns false for a content URI and would wrongly report the
      // file as missing.
      if (!await MediaStoreFiles.exists(local!.filePath!)) {
        ref.read(downloadProvider.notifier).markMissingFile(local.id);
        onMessage(l.downloadFileMissing);
        return false;
      }
      // MediaStore-published downloads live at a content:// URI, which
      // OpenFilex cannot open — those go through the platform channel.
      if (MediaStoreFiles.isContentUri(local.filePath!)) {
        final opened = await MediaStoreFiles.open(local.filePath!);
        if (!opened) onMessage(l.openFileFailed);
        return false;
      }
      final result = await OpenFilex.open(
        local.filePath!,
        type: MediaStoreFiles.mimeTypeForPath(local.filePath!),
      );
      if (result.type == ResultType.done) return false;
      onMessage(result.message);
    } catch (error) {
      onMessage(friendlyErrorText(error, l));
    }
    return false;
  }
  return true;
}
