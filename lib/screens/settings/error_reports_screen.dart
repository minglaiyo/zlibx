// Error report list, ported from the Kotlin rewrite
// (feature/errorreport/ErrorReportsScreen.kt): expandable cards,
// copy/share/delete per report, copy-all and clear-all on top.
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../services/error_report/error_report_formatter.dart';
import '../../services/error_report/error_report_models.dart';
import '../../services/error_report/error_reporter.dart';
import '../../utils/app_snack.dart';
import '../../widgets/responsive_content.dart';

class ErrorReportsScreen extends StatefulWidget {
  const ErrorReportsScreen({super.key});

  @override
  State<ErrorReportsScreen> createState() => _ErrorReportsScreenState();
}

class _ErrorReportsScreenState extends State<ErrorReportsScreen> {
  List<ErrorReport> _reports = const [];
  String? _expandedId;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  void _refresh() {
    setState(() => _reports = ErrorReporter.global.listReports());
  }

  Future<void> _copy(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    showAppSnack(context, AppLocalizations.of(context)!.errorReportsCopied);
  }

  Future<void> _share(ErrorReport report) async {
    await SharePlus.instance.share(
      ShareParams(
        text: ErrorReportFormatter.format(report),
        subject: 'zlibx 错误报告',
      ),
    );
  }

  Future<void> _confirmClear() async {
    final t = AppLocalizations.of(context)!;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        content: Text(t.errorReportsClearConfirm),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(t.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(
              t.delete,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        ],
      ),
    );
    if (ok == true) {
      await ErrorReporter.global.clearReports();
      if (!mounted) return;
      _expandedId = null;
      _refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context)!;
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(t.errorReports),
            Text(
              t.errorReportsCount(_reports.length),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
      body: ResponsiveContent(child: _reports.isEmpty
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.bug_report_outlined, size: 48),
                  const SizedBox(height: 12),
                  Text(t.errorReportsEmpty),
                ],
              ),
            )
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: Row(
                    children: [
                      TextButton.icon(
                        onPressed: () =>
                            _copy(ErrorReportFormatter.formatAll(_reports)),
                        icon: const Icon(Icons.copy_all_outlined),
                        label: Text(t.errorReportsCopyAll),
                      ),
                      const Spacer(),
                      TextButton.icon(
                        onPressed: _confirmClear,
                        icon: const Icon(Icons.delete_sweep_outlined),
                        label: Text(t.errorReportsClearAll),
                        style: TextButton.styleFrom(
                          foregroundColor:
                              Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    padding: const EdgeInsets.all(16),
                    itemCount: _reports.length,
                    itemBuilder: (context, index) =>
                        _reportCard(_reports[index]),
                  ),
                ),
              ],
            )),
    );
  }

  Widget _reportCard(ErrorReport report) {
    final t = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final expanded = _expandedId == report.id;
    final summary = report.message.isNotEmpty
        ? report.message
        : (report.source.isNotEmpty
              ? report.source
              : t.errorReportsNoSummary);
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: InkWell(
        onTap: () =>
            setState(() => _expandedId = expanded ? null : report.id),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  _badge(
                    report.severity.label,
                    report.severity == ErrorSeverity.fatal
                        ? theme.colorScheme.error
                        : theme.colorScheme.errorContainer,
                    report.severity == ErrorSeverity.fatal
                        ? theme.colorScheme.onError
                        : theme.colorScheme.onErrorContainer,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    report.category.label,
                    style: theme.textTheme.labelMedium,
                  ),
                  if (report.occurrenceCount > 1) ...[
                    const SizedBox(width: 8),
                    Text(
                      '×${report.occurrenceCount}',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: theme.colorScheme.error,
                      ),
                    ),
                  ],
                  const Spacer(),
                  Icon(expanded ? Icons.expand_less : Icons.expand_more),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                summary,
                maxLines: expanded ? null : 2,
                overflow: expanded ? null : TextOverflow.ellipsis,
              ),
              const SizedBox(height: 4),
              Text(
                '${report.source.isEmpty ? '?' : report.source} · '
                '${ErrorReportFormatter.formatShortTime(report.lastTimestamp)}',
                style: theme.textTheme.bodySmall,
              ),
              if (expanded) ...[
                const SizedBox(height: 12),
                SelectableText(
                  ErrorReportFormatter.format(report),
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                ),
              ],
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () =>
                        _copy(ErrorReportFormatter.format(report)),
                    child: Text(t.errorReportsCopy),
                  ),
                  TextButton(
                    onPressed: () => _share(report),
                    child: Text(t.share),
                  ),
                  TextButton(
                    onPressed: () async {
                      await ErrorReporter.global.deleteReport(report.id);
                      if (!mounted) return;
                      if (_expandedId == report.id) _expandedId = null;
                      _refresh();
                    },
                    style: TextButton.styleFrom(
                      foregroundColor: theme.colorScheme.error,
                    ),
                    child: Text(t.delete),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _badge(String label, Color background, Color foreground) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: TextStyle(color: foreground, fontSize: 12),
      ),
    );
  }
}
