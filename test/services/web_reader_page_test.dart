import 'package:flutter_test/flutter_test.dart';
import 'package:zlibx/services/web_reader_page.dart';

/// The desktop reader is one generated HTML page with an inline module
/// script. These tests pin the pieces that are easy to break while
/// editing that raw string: escaping, the shortcut settings UI, and the
/// action/dispatch table behind user-configurable key bindings.
void main() {
  late String page;

  setUpAll(() {
    page = buildReaderPage(index: 3, title: '书名 & <tag>', bookKey: 'k3');
  });

  test('escapes the title and injects the per-book config', () {
    expect(page, contains('&lt;tag&gt;'));
    expect(page, isNot(contains('<tag>')));
    expect(page, contains('/book/3'));
    expect(page, contains('"k3"'));
  });

  group('customizable shortcuts', () {
    test('ships the shortcut settings UI', () {
      expect(page, contains('id="btn-keys"'));
      expect(page, contains('id="keys-modal"'));
      expect(page, contains('id="keys-list"'));
      expect(page, contains("const KEYS_KEY = 'zlibx:keys:v1';"));
    });

    test('keeps paging defaults and wires every reader action', () {
      expect(page, contains("['ArrowLeft', 'PageUp']"));
      expect(page, contains("['ArrowRight', 'PageDown', 'Space']"));
      for (final id in ['prev', 'next', 'font-', 'font+', 'theme', 'toc', 'begin', 'end']) {
        expect(page, contains("case '$id':"), reason: 'action $id is dispatchable');
      }
    });

    test('records keys before dispatching, including inside the book iframe', () {
      expect(page, contains('function onKey(e)'));
      expect(page, contains('startCapture(a.id, idx, b)'));
      expect(page, contains("addEventListener('keydown', onKey, true)"));
      expect(page, contains("doc.addEventListener('keydown', onKey, true)"));
    });
  });
}
