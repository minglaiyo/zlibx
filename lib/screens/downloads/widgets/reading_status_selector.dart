// Reading-status UI for downloaded books, ported from
// OpenlibExtended v1.9.0-beta1 (commit b064ab4): a three-chip
// selector (Unread / In progress / Completed), a small status tag
// for download cards, and the long-press manage sheet that hosts
// the selector.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../../models/reading_status.dart';
import '../../../providers/reading_status_provider.dart';
import '../../../theme/app_colors.dart';
import '../../../utils/app_snack.dart';

// The three-choice selector: one ChoiceChip per status, laid out in
// a Wrap like upstream's ReadingStatusSelector.
class ReadingStatusSelector extends StatelessWidget {
  const ReadingStatusSelector({
    super.key,
    required this.current,
    required this.onSelected,
  });

  final ReadingStatus current;
  final ValueChanged<ReadingStatus> onSelected;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final labels = <ReadingStatus, String>{
      ReadingStatus.unread: l.statusUnread,
      ReadingStatus.inProgress: l.statusInProgress,
      ReadingStatus.completed: l.statusCompleted,
    };
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final status in ReadingStatus.values)
          ChoiceChip(
            key: ValueKey('reading-status-chip-${status.key}'),
            label: Text(labels[status]!),
            selected: current == status,
            onSelected: (_) => onSelected(status),
          ),
      ],
    );
  }
}

// Small pill tag for a download card, in the same visual language
// as the download-status label next to it: tinted background, bold
// label. Unread is the default and shows nothing — the card stays
// uncluttered until the user marks a book.
class ReadingStatusTag extends StatelessWidget {
  const ReadingStatusTag({super.key, required this.status});

  final ReadingStatus status;

  @override
  Widget build(BuildContext context) {
    if (status == ReadingStatus.unread) return const SizedBox.shrink();
    final l = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final (label, color) = switch (status) {
      ReadingStatus.inProgress => (l.statusInProgress, cs.primary),
      ReadingStatus.completed => (l.statusCompleted, AppColors.success),
      ReadingStatus.unread => ('', cs.primary),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: color,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

// Long-press manage sheet for a downloaded book: the book title on
// top, the status selector below. Tapping a chip saves the status
// and closes the sheet; a failed save leaves the sheet open with a
// snack so the user can retry.
Future<void> showReadingStatusSheet(
  BuildContext context,
  WidgetRef ref, {
  required String bookId,
  required String title,
}) async {
  final l = AppLocalizations.of(context)!;
  final current = ref.read(readingStatusProvider)[bookId] ??
      ReadingStatus.unread;
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l.readingStatus,
              style: Theme.of(sheetContext).textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(sheetContext).textTheme.bodySmall?.copyWith(
                color: Theme.of(sheetContext).colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            ReadingStatusSelector(
              current: current,
              onSelected: (status) async {
                try {
                  await ref
                      .read(readingStatusProvider.notifier)
                      .setStatus(bookId, status);
                } catch (_) {
                  if (sheetContext.mounted) {
                    showAppSnack(
                      sheetContext,
                      AppLocalizations.of(sheetContext)!
                          .readingStatusSaveFailed,
                    );
                  }
                  return;
                }
                if (sheetContext.mounted) Navigator.pop(sheetContext);
              },
            ),
          ],
        ),
      ),
    ),
  );
}
