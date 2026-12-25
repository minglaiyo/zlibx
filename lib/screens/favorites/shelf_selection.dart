// Batch selection state for the favorites shelf: the select-mode
// state machine, the batch-remove confirm dialog, and the
// selection-mode bottom bar. Split out of favorites_screen.dart —
// the screen keeps the filters, the list body and the category
// host, and listens to the controller for rebuilds.

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../models/unified_shelf_item.dart';

/// Select-mode state for one favorites screen: whether select mode
/// is on and which library ids are selected. The screen listens
/// and rebuilds (see [ShelfSelectionController]); the controller
/// never calls setState and never holds a BuildContext.
class ShelfSelectionController extends ChangeNotifier {
  bool _isSelectMode = false;

  /// The selected library ids (live set; the list body reads it
  /// directly, the same instance the controller mutates).
  final Set<int> selectedBookIds = {};

  bool _disposed = false;

  bool get isSelectMode => _isSelectMode;

  void toggle(int id) {
    if (_disposed) return;
    if (!selectedBookIds.add(id)) selectedBookIds.remove(id);
    notifyListeners();
  }

  /// Enter select mode with [id] already selected (long-press).
  void enter(int id) {
    if (_disposed) return;
    unawaited(HapticFeedback.mediumImpact());
    _isSelectMode = true;
    selectedBookIds.add(id);
    notifyListeners();
  }

  void exit() {
    if (_disposed) return;
    if (!_isSelectMode && selectedBookIds.isEmpty) return;
    _isSelectMode = false;
    selectedBookIds.clear();
    notifyListeners();
  }

  /// Select-all over the visible library ids: if all of them are
  /// already selected, deselect them; otherwise select them all.
  void selectAllVisible(Set<int> visibleIds) {
    if (_disposed) return;
    if (visibleIds.isNotEmpty && selectedBookIds.containsAll(visibleIds)) {
      selectedBookIds.removeAll(visibleIds);
    } else {
      selectedBookIds.addAll(visibleIds);
    }
    notifyListeners();
  }

  /// Batch remove: run [remove] over [ids], then leave select mode
  /// — exactly once, after every book was processed (the refresh
  /// happens inside [remove], not per book).
  Future<void> batchRemove(
    List<String> ids,
    Future<void> Function(List<String> ids) remove,
  ) async {
    if (_disposed) return;
    await remove(ids);
    exit();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Batch-remove confirm dialog: shows the count, and on confirm
/// pops the dialog and runs [onConfirm] (fire-and-forget, as the
/// screen did before the split).
void confirmBatchRemove(
  BuildContext context,
  AppLocalizations l,
  List<String> ids,
  Future<void> Function() onConfirm,
) {
  if (ids.isEmpty) return;
  showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(l.confirmRemoveTitle),
      content: Text(l.confirmRemoveMsg(ids.length)),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: Text(l.cancel),
        ),
        FilledButton(
          onPressed: () {
            Navigator.pop(dialogContext);
            unawaited(onConfirm());
          },
          // 危险操作按钮统一走主题 error 色（此前硬编码 Colors.red[400]，
          // 动态取色/深色模式下与全局错误色不一致）。
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(dialogContext).colorScheme.error,
          ),
          child: Text(l.remove),
        ),
      ],
    ),
  );
}

/// The selection-mode bottom bar: "add to category" over the
/// selected library items, and "batch remove". Pure UI — the
/// screen wires the callbacks.
class SelectionBottomBar extends StatelessWidget {
  const SelectionBottomBar({
    super.key,
    required this.visible,
    required this.selectedBookIds,
    required this.onAddToCategory,
    required this.onRemove,
  });

  final List<UnifiedShelfItem> visible;
  final Set<int> selectedBookIds;
  final ValueChanged<List<UnifiedShelfItem>> onAddToCategory;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.06),
            blurRadius: 10,
            offset: const Offset(0, -4),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
          child: Row(
            children: [
              _SelectionActionButton(
                icon: Icons.label_outline_rounded,
                label: AppLocalizations.of(context)!.shelfAddToCategory,
                onPressed: () => onAddToCategory(
                  visible
                      .where(
                        (item) =>
                            item.source == ShelfSource.library &&
                            selectedBookIds.contains(
                              int.tryParse(item.rawBookId),
                            ),
                      )
                      .toList(),
                ),
              ),
              _SelectionActionButton(
                icon: Icons.delete_outline_rounded,
                label: AppLocalizations.of(context)!.batchRemove,
                onPressed: onRemove,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SelectionActionButton extends StatelessWidget {
  const _SelectionActionButton({
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Expanded(
    child: TextButton(
      onPressed: onPressed,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 21),
          const SizedBox(height: 2),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12),
          ),
        ],
      ),
    ),
  );
}
