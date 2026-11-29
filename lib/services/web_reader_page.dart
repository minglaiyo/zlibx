// The web reader's host page (served at /read/<index>).
//
// Runs in the user's own desktop browser, so JavaScript is fine here
// (unlike the plain-HTML home page). It loads the vendored foliate-js
// `view.js` from /reader-assets/, fetches the book bytes from
// /book/<index>, and provides the UI: table-of-contents sidebar, prev /
// next paging, a clickable progress bar, saved position, font size,
// typography (line height / margin / font family), a light / dark theme,
// and an annotations sidebar whose items preview in place without ever
// navigating to another page. In fullscreen the chrome is hidden immediately;
// paging (keys or
// clicks on the page) never reveals it — only moving the pointer to the
// top/bottom edge or using a control does, then it auto-hides again.
// Reader actions are driven by user-configurable keyboard shortcuts
// (⌨ button); ? shows a cheat sheet of the current bindings. Shortcuts
// can be edited per book or for all books. Position and settings live
// in the browser's localStorage, keyed per book.
//
// Large books: the page does NOT download the whole file before showing
// anything. A 1-byte Range probe finds the size; big epub / cbz / mobi
// books are then opened through a file-like object that fetches byte
// ranges on demand (and falls back to a full download with a progress
// readout if that fails); everything else is downloaded with progress.
// The script lives in raw strings (see web_reader/) so JavaScript needs
// no Dart escaping; only the per-book values are interpolated, through
// a small config <script>.
import 'dart:convert';

import 'web_reader/reader_page_template.dart';
import 'web_reader/reader_script_annotations.dart';
import 'web_reader/reader_script_boot.dart';
import 'web_reader/reader_script_core.dart';

/// Minimal HTML escaping for text placed in element content / attributes.
String escapeHtml(String s) =>
    const HtmlEscape(HtmlEscapeMode.attribute).convert(s);

/// JSON string literal that is safe inside an inline <script>.
String _jsString(String s) =>
    jsonEncode(s).replaceAll('<', r'\u003c').replaceAll('>', r'\u003e');

/// Build the reader page for the book at snapshot [index].
///
/// [bookKey] identifies the book for the saved position (stable across
/// service restarts: it is derived from the book's own identity, not
/// from [index], which only lives for one snapshot).
String buildReaderPage({
  required int index,
  required String title,
  required String bookKey,
}) {
  final escapedTitle = escapeHtml(title);
  return '''<!DOCTYPE html>
<html lang="zh">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>$escapedTitle</title>
$readerCss
</head>
${readerBodyHtml(escapedTitle)}
<script>window.__ZLIBX = { url: ${_jsString('/book/$index')}, key: ${_jsString(bookKey)} };</script>
<script type="module">
${readerScriptCore + readerScriptAnnotations + readerScriptBoot}
</script>
</body>
</html>''';
}
