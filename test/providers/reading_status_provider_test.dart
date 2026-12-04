// Manual reading status (ported from OpenlibExtended b064ab4):
// enum parsing, default unread, and the library-box round-trip
// (`readingStatus:<bookId>` keys). Plain test() with real async —
// Hive writes complete here, unlike under testWidgets' FakeAsync.
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:zlibx/models/reading_status.dart';
import 'package:zlibx/providers/reading_status_provider.dart';
import 'package:zlibx/services/hive_service.dart';
import 'package:zlibx/services/storage/storage_keys.dart';

void main() {
  group('ReadingStatus.fromKey', () {
    test('three legal keys parse', () {
      expect(ReadingStatus.fromKey('unread'), ReadingStatus.unread);
      expect(ReadingStatus.fromKey('inProgress'), ReadingStatus.inProgress);
      expect(ReadingStatus.fromKey('completed'), ReadingStatus.completed);
    });

    test('illegal, empty and null keys return null', () {
      expect(ReadingStatus.fromKey('done'), isNull);
      expect(ReadingStatus.fromKey(''), isNull);
      expect(ReadingStatus.fromKey(null), isNull);
    });

    test('key round-trips through the enum', () {
      for (final status in ReadingStatus.values) {
        expect(ReadingStatus.fromKey(status.key), status);
      }
    });
  });

  group('readingStatusProvider', () {
    Directory? hiveDir;

    setUpAll(() async {
      hiveDir = await Directory.systemTemp.createTemp('reading_status');
      Hive.init(hiveDir!.path);
      await Hive.openBox(HiveService.libraryBoxName);
    });

    tearDownAll(() async {
      await Hive.close();
      await hiveDir?.delete(recursive: true);
    });

    setUp(() async {
      await HiveService.libraryBox.clear();
    });

    test('no stored key means unread', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      expect(
        container.read(readingStatusProvider.notifier).statusFor('42'),
        ReadingStatus.unread,
      );
      expect(container.read(readingStatusProvider), isEmpty);
    });

    test('setStatus writes the key and publishes state', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(readingStatusProvider.notifier);

      await notifier.setStatus('42', ReadingStatus.completed);
      expect(notifier.statusFor('42'), ReadingStatus.completed);
      expect(
        HiveService.libraryBox.get(readingStatusKeyFor('42')),
        'completed',
      );

      await notifier.setStatus('42', ReadingStatus.inProgress);
      expect(notifier.statusFor('42'), ReadingStatus.inProgress);
      expect(
        HiveService.libraryBox.get(readingStatusKeyFor('42')),
        'inProgress',
      );
    });

    test('setting unread deletes the key', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(readingStatusProvider.notifier);

      await notifier.setStatus('42', ReadingStatus.completed);
      expect(
        HiveService.libraryBox.containsKey(readingStatusKeyFor('42')),
        isTrue,
      );
      await notifier.setStatus('42', ReadingStatus.unread);
      expect(notifier.statusFor('42'), ReadingStatus.unread);
      expect(
        HiveService.libraryBox.containsKey(readingStatusKeyFor('42')),
        isFalse,
      );
      expect(container.read(readingStatusProvider), isEmpty);
    });

    test('a pre-seeded key loads on build; a bogus value is ignored',
        () async {
      final box = HiveService.libraryBox;
      await box.put(readingStatusKeyFor('7'), 'completed');
      await box.put(readingStatusKeyFor('8'), 'bogus');
      await box.put(readingStatusKeyFor('9'), 'unread');

      final container = ProviderContainer();
      addTearDown(container.dispose);
      final state = container.read(readingStatusProvider);
      expect(state, {'7': ReadingStatus.completed});
      expect(
        container.read(readingStatusProvider.notifier).statusFor('8'),
        ReadingStatus.unread,
      );
      expect(
        container.read(readingStatusProvider.notifier).statusFor('9'),
        ReadingStatus.unread,
      );
    });
  });
}
