// Detail-page reading-status menu (ported from OpenlibExtended
// b064ab4): the hero top bar shows the menu only for downloaded
// books; picking a status saves it and marks the current one with a
// check.
//
// The hero is a sliver, so it is pumped inside a CustomScrollView.
// The provider is overridden with an in-memory notifier: Hive writes
// inside testWidgets do not complete under FakeAsync, and persistence
// is covered by reading_status_provider_test.dart.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zlibx/l10n/generated/app_localizations.dart';
import 'package:zlibx/models/display_book.dart';
import 'package:zlibx/models/reading_status.dart';
import 'package:zlibx/providers/reading_status_provider.dart';
import 'package:zlibx/screens/book_detail/widgets/book_hero_section.dart';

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

const _book = DisplayBook(
  id: '7',
  title: 'Hero book',
  author: 'An author',
  source: BookSource.zlibrary,
);

Widget app({
  required bool isDownloaded,
  Map<String, ReadingStatus> statuses = const {},
}) => ProviderScope(
  overrides: [
    readingStatusProvider.overrideWith(
      () => _MemoryReadingStatusNotifier(statuses),
    ),
  ],
  child: MaterialApp(
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(disableAnimations: true),
      child: child!,
    ),
    home: Scaffold(
      body: CustomScrollView(
        slivers: [
          BookHeroSection(
            book: _book,
            isFavorited: false,
            isDownloaded: isDownloaded,
          ),
        ],
      ),
    ),
  ),
);

void main() {
  testWidgets('menu hidden when the book is not downloaded', (
    tester,
  ) async {
    await tester.pumpWidget(app(isDownloaded: false));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('reading-status-menu')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('menu offers three statuses and saves the pick', (
    tester,
  ) async {
    final container = ProviderContainer(
      overrides: [
        readingStatusProvider.overrideWith(
          () => _MemoryReadingStatusNotifier({}),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(disableAnimations: true),
            child: child!,
          ),
          home: Scaffold(
            body: CustomScrollView(
              slivers: [
                BookHeroSection(
                  book: _book,
                  isFavorited: false,
                  isDownloaded: true,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('reading-status-menu')));
    await tester.pumpAndSettle();
    expect(find.text('Unread'), findsOneWidget);
    expect(find.text('In progress'), findsOneWidget);
    expect(find.text('Completed'), findsOneWidget);
    // Nothing marked yet: the default (Unread) is the current status,
    // so its row carries the check mark.
    expect(find.byIcon(Icons.check), findsOneWidget);

    await tester.tap(find.text('In progress'));
    await tester.pumpAndSettle();
    expect(
      container.read(readingStatusProvider),
      {'7': ReadingStatus.inProgress},
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('current status carries a check mark in the menu', (
    tester,
  ) async {
    await tester.pumpWidget(
      app(
        isDownloaded: true,
        statuses: const {'7': ReadingStatus.completed},
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('reading-status-menu')));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.check), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
