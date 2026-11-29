import 'package:flutter_test/flutter_test.dart';
import 'package:zlibx/services/web_reader_page.dart';

/// The desktop reader is one generated HTML page with an inline module
/// script. These tests pin the pieces that are easy to break while
/// editing that raw string: escaping, the shortcut settings UI and
/// dispatch table, the progress bar, cheat sheet, typography controls,
/// fullscreen and the per-book storage keys.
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
      for (final id in [
        'prev', 'next', 'font-', 'font+', 'theme', 'toc',
        'begin', 'end', 'help', 'fullscreen',
      ]) {
        expect(page, contains("case '$id':"), reason: 'action $id is dispatchable');
      }
    });

    test('records keys before dispatching, including inside the book iframe', () {
      expect(page, contains('function onKey(e)'));
      expect(page, contains('startCapture(a.id, idx, b)'));
      expect(page, contains("addEventListener('keydown', onKey, true)"));
      expect(page, contains("doc.addEventListener('keydown', onKey, true)"));
    });

    test('stores bindings per book with a global fallback', () {
      expect(page, contains("const BOOK_KEYS_KEY = KEYS_KEY + ':' + BOOK_KEY;"));
      expect(page, contains('id="keys-scope"'));
      expect(page, contains("scope === 'book' ? BOOK_KEYS_KEY : KEYS_KEY"));
      expect(page, contains('store.remove(BOOK_KEYS_KEY)'));
    });
  });

  group('reading chrome', () {
    test('has a clickable progress bar driven by relocate events', () {
      expect(page, contains('id="progress"'));
      expect(page, contains('id="progress-fill"'));
      expect(page, contains('role="slider"'));
      expect(page, contains('setProgress(d.fraction)'));
      expect(page, contains('jumpTo(fractionAt(e.clientX))'));
      expect(page, contains("e.key === 'ArrowLeft' || e.key === 'ArrowDown'"));
    });

    test('ships the ? cheat sheet', () {
      expect(page, contains('id="help-modal"'));
      expect(page, contains("id: 'help', label: K.help, def: ['Shift+?']"));
      expect(page, contains("e.code === 'Slash' && e.shiftKey"));
      expect(page, contains('toggleHelp()'));
    });

    test('offers typography controls applied through the renderer', () {
      expect(page, contains('const STYLE_KEY = \'zlibx:style:\' + BOOK_KEY;'));
      expect(page, contains('id="style-modal"'));
      expect(page, contains("'line-height:' + type.lineHeight"));
      expect(page, contains("!important;font-family:' + FONT_FAMILIES[type.font]"));
      expect(page, contains("'body{padding-left:' + type.margin"));
    });

    test('adds immersive fullscreen that collapses chrome while paging', () {
      expect(page, contains('id="btn-fullscreen"'));
      expect(page, contains('document.documentElement.requestFullscreen()'));
      expect(page, contains('body.idle #bar, body.idle #foot'));
      expect(page, contains('max-height: 0; padding-top: 0; padding-bottom: 0; border-width: 0'));
      expect(page, contains('document.addEventListener(\'fullscreenchange\''));
      expect(page, contains('const CHROME_EDGE = 56'));
      expect(page, contains('function revealChrome()'));
      expect(page, contains('function hideChromeSoon(delay = 600)'));
      expect(page, contains('function pointerAtEdge()'));
      expect(page, contains('movement in the middle cannot keep pushing the deadline back'));
      // Paging shortcuts and clicks on the page must not wake the bars.
      expect(page, isNot(contains('function wakeChrome')));
      expect(page, contains('// Deliberately do not reveal the chrome here'));
      expect(page, contains('Clicking the page to turn a page must NOT reveal the chrome'));
      expect(page, contains('active.matches(\':focus-visible\')'));
    });
  });

  group('annotations', () {
    test('stores notes per book and lists them in a sidebar', () {
      expect(page, contains("const NOTE_KEY = 'zlibx:notes:' + BOOK_KEY;"));
      expect(page, contains('id="btn-notes"'));
      expect(page, contains('<nav id="notes" hidden></nav>'));
      expect(page, contains('function renderNotes()'));
      expect(page, contains("row.className = 'note-item'"));
      expect(page, contains('id="note-modal"'));
    });

    test('previews list items in place without navigating', () {
      expect(page, contains('Preview ONLY. Deliberately no view.showAnnotation() / goTo() here.'));
      expect(page, contains('showNotePop(n, { left: r.right + 8, bottom: r.top })'));
      expect(page, isNot(contains('view.showAnnotation(note)')));
      expect(page, contains('v.addEventListener(\'show-annotation\''));
    });

    test('creates CFI-backed highlights from a text selection', () {
      expect(page, contains("doc.addEventListener('mouseup', () => checkSelection(doc))"));
      expect(page, contains('view.getCFI(idx, range)'));
      expect(page, contains('view.addAnnotation(note)'));
      expect(page, contains("await import('/reader-assets/overlayer.js')"));
      expect(page, contains('d.draw(Overlayer.highlight, { color })'));
    });
  });

  group('in-book marginal notes', () {
    test('cancels foliate navigation so marginal links never jump pages', () {
      expect(page, contains("v.addEventListener('link', onBookLink)"));
      expect(page, contains('if (!isMarginalLink(a)) return; // normal TOC / chapter links navigate as before'));
      expect(page, contains('e.preventDefault();             // foliate will NOT call goTo()'));
    });

    test('recognizes noteref and 旁批 links and previews their text in place', () {
      expect(page, contains("if (/\\b(noteref|footnote|annotation|note)\\b/.test(type)) return true;"));
      expect(page, contains("return /^旁批/.test((a.textContent || '').trim());"));
      expect(page, contains('resolveNoteAnchor(book, fullHref, doc)'));
      expect(page, contains('showNotePop({ note: chip, text: \'\' }, rect)'));
      expect(page, contains("if (body && body !== chip) showNotePop({ note: body, text: chip }, rect);"));
    });
  });
}
