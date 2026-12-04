// Manual reading status (ported from OpenlibExtended b064ab4) on
// the downloads screen: the card tag, the status filter row, and
// the long-press manage sheet.
//
// The provider is overridden with an in-memory notifier: Hive writes
// inside testWidgets do not complete under FakeAsync (see
// settings_privacy_incognito_test), so persistence itself is covered
// by reading_status_provider_test.dart and this file only exercises
// the UI wiring.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:olib_api_plugin/olib_api_plugin.dart';
import 'package:zlibx/l10n/generated/app_localizations.dart';
import 'package:zlibx/models/reading_status.dart';
import 'package:zlibx/providers/download_provider.dart';
import 'package:zlibx/providers/reading_status_provider.dart';
import 'package:zlibx/screens/downloads/local_downloads_screen.dart';
import 'package:zlibx/services/hive_service.dart';

class _MemoryReadingStatusNotifier extends ReadingStatusNotifier {
  _MemoryReadingStatusNotifier(this._initial);

  final Map<String, ReadingStatus> _initial;

  @override
  Map<String, ReadingStatus> build() => Map.of(_initial);

  @override
  Future<void> setStatus(String bookId, ReadingStatus status) async {
    if (status == ReadingStatus.unread) {
      state = Map.of(state)..remove(bookId);
    } else {
      state = {...state, bookId: status};
    }
  }
}

DownloadTask _task(String id, String title) => DownloadTask(
  id: id,
  book: Book(id: int.parse(id), title: title, author: 'A'),
  status: DownloadStatus.completed,
  downloadedAt: DateTime(2026, 11, 18, 10),
  fileSize: 1024,
);

Widget app(List<Override> overrides) => ProviderScope(
  overrides: overrides,
  child: MaterialApp(
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(disableAnimations: true),
      child: child!,
    ),
    home: const LocalDownloadsScreen(),
  ),
);

void main() {
  Directory? hiveDir;

  setUpAll(() async {
    hiveDir = await Directory.systemTemp.createTemp(
      'downloads_reading_status',
    );
    Hive.init(hiveDir!.path);
    await Hive.openBox(HiveService.settingsBoxName);
    await Hive.openBox(HiveService.libraryBoxName);
  });

  tearDownAll(() async {
    await Hive.close();
    await hiveDir!.delete(recursive: true);
  });

  List<Override> overrides() => [
    downloadListStructureProvider.overrideWithValue(
      DownloadListStructure(
        ongoingIds: [],
        completedIds: ['1', '2'],
        completedDates: {
          '1': DateTime(2026, 11, 18, 10),
          '2': DateTime(2026, 11, 18, 10),
        },
      ),
    ),
    downloadTaskProvider('1').overrideWithValue(_task('1', 'Downloaded one')),
    downloadTaskProvider('2').overrideWithValue(_task('2', 'Downloaded two')),
    readingStatusProvider.overrideWith(
      () => _MemoryReadingStatusNotifier({
        '2': ReadingStatus.completed,
      }),
    ),
  ];

  Future<void> openCompletedTab(WidgetTester tester) async {
    await tester.pumpWidget(app(overrides()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Completed (2)'));
    await tester.pumpAndSettle();
  }

  testWidgets('card shows the status tag only for marked books', (
    tester,
  ) async {
    await openCompletedTab(tester);

    // Book 2 was seeded as completed; book 1 has no status (unread
    // shows no tag — it is the default).
    expect(
      find.byKey(const ValueKey('reading-status-tag-2')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('reading-status-tag-1')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('status filter chips count and filter the list', (
    tester,
  ) async {
    await openCompletedTab(tester);

    expect(find.textContaining('All 2'), findsOneWidget);
    expect(find.textContaining('Unread 1'), findsOneWidget);
    expect(find.textContaining('In progress 0'), findsOneWidget);
    expect(find.textContaining('Completed 1'), findsOneWidget);

    await tester.tap(find.textContaining('Completed 1'));
    await tester.pumpAndSettle();
    expect(find.text('Downloaded one'), findsNothing);
    expect(find.text('Downloaded two'), findsOneWidget);

    // The status filter stacks with nothing else here; back to all.
    await tester.tap(find.textContaining('All 2'));
    await tester.pumpAndSettle();
    expect(find.text('Downloaded one'), findsOneWidget);
    expect(find.text('Downloaded two'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('long-press opens the sheet; picking a status marks the card',
      (tester) async {
    await openCompletedTab(tester);

    await tester.longPress(find.text('Downloaded one'));
    await tester.pumpAndSettle();
    expect(find.text('Reading status'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('reading-status-chip-completed')),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const ValueKey('reading-status-chip-completed')),
    );
    await tester.pumpAndSettle();

    // The sheet closed and book 1 now carries the tag; the filter
    // counts followed (Completed 2, Unread 0).
    expect(find.text('Reading status'), findsNothing);
    expect(
      find.byKey(const ValueKey('reading-status-tag-1')),
      findsOneWidget,
    );
    expect(find.textContaining('Completed 2'), findsOneWidget);
    expect(find.textContaining('Unread 0'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
