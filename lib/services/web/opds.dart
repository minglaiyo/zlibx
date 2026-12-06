// OPDS 1.2 catalog for the LAN web service.
//
// Exposes the same [WebSnapshot] the HTML pages use as an Atom/OPDS
// feed, so e-reader apps (KOReader, Readest, Thorium, Calibre's OPDS
// client, ...) can browse and download the books already on this
// phone without a browser. Two acquisition feeds are offered:
//
//   /opds                navigation feed (entry point)
//   /opds/downloaded     every file on this phone (acquisition)
//   /opds/library        shelf books that are present on the phone
//   /opds/search?q=...   title/author substring search
//
// Downloads reuse the existing /download/<index> route, which already
// streams from disk with Range support. Every href carries the same
// one-time access token the HTML pages use; `WebRoutes._gate` lets a
// valid query token through on the OPDS surface without the 302-to-
// cookie dance (OPDS clients do not reliably persist cookies).
//
// Pure string building — no socket, no file access — so it is unit
// testable next to the other web routes.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../web_reader_page.dart' show escapeHtml;
import 'web_types.dart';

const String _atomNs = 'http://www.w3.org/2005/Atom';
const String _opdsNs = 'http://opds-spec.org/2010/catalog';
const String _navType =
    'application/atom+xml;profile=opds-catalog;kind=navigation';
const String _acqType =
    'application/atom+xml;profile=opds-catalog;kind=acquisition';

class OpdsCatalog {
  /// Absolute base, e.g. `http://192.168.1.5:8080` (no trailing slash).
  final String baseUrl;

  /// The current access token; appended as `?t=` to every href.
  final String? token;

  const OpdsCatalog({required this.baseUrl, this.token});

  /// `baseUrl + path`, with the token (and any [extra] query) attached.
  String _href(String path, [Map<String, String>? extra]) {
    final params = <String, String>{...?extra};
    final tok = token;
    if (tok != null && tok.isNotEmpty) params['t'] = tok;
    final uri = Uri.parse('$baseUrl$path');
    return params.isEmpty
        ? uri.toString()
        : uri.replace(queryParameters: params).toString();
  }

  static String _iso(DateTime now) => now.toUtc().toIso8601String();

  /// Search link with the literal `{searchTerms}` OpenSearch template.
  /// Built by hand: [Uri] would percent-encode the braces
  /// (`%7BsearchTerms%7D`) and OPDS clients would not recognise the
  /// search template.
  String _searchHref() {
    final base = _href('/opds/search');
    return base.contains('?')
        ? '$base&q={searchTerms}'
        : '$base?q={searchTerms}';
  }

  /// The catalog root: a navigation feed with two subsections plus an
  /// OpenSearch descriptor link (`{searchTerms}` is the OPDS template
  /// placeholder, kept verbatim).
  WebResponse navigationFeed(WebSnapshot snapshot, DateTime now) {
    final updated = _iso(now);
    final b = StringBuffer();
    b.writeln('<?xml version="1.0" encoding="UTF-8"?>');
    b.writeln('<feed xmlns="$_atomNs" xmlns:opds="$_opdsNs">');
    b.writeln('<id>urn:zlibx:root</id>');
    b.writeln('<title>zlibx</title>');
    b.writeln('<updated>$updated</updated>');
    b.writeln('<author><name>zlibx</name></author>');
    b.writeln('<link rel="self" href="${escapeHtml(_href('/opds'))}" '
        'type="$_navType"/>');
    b.writeln('<link rel="start" href="${escapeHtml(_href('/opds'))}" '
        'type="$_navType"/>');
    b.writeln('<link rel="search" '
        'href="${escapeHtml(_searchHref())}" '
        'type="application/atom+xml"/>');
    b.writeln(
      _navEntry(
        id: 'urn:zlibx:downloaded',
        title: 'Downloaded',
        summary: '${snapshot.files.length} file(s) on this phone',
        href: _href('/opds/downloaded'),
        type: _acqType,
        updated: updated,
      ),
    );
    b.writeln(
      _navEntry(
        id: 'urn:zlibx:library',
        title: 'Library',
        summary: '${snapshot.library.length} book(s) on the shelf',
        href: _href('/opds/library'),
        type: _acqType,
        updated: updated,
      ),
    );
    b.writeln('</feed>');
    return _xml(b.toString(), _navType);
  }

  /// Acquisition feed of the downloaded files ([library] false) or of
  /// shelf books present on this phone ([library] true). Library rows
  /// without a local file are skipped: OPDS acquisitions need bytes.
  WebResponse acquisitionFeed(
    WebSnapshot snapshot,
    DateTime now, {
    required bool library,
  }) {
    final updated = _iso(now);
    final b = StringBuffer();
    b.writeln('<?xml version="1.0" encoding="UTF-8"?>');
    b.writeln('<feed xmlns="$_atomNs" xmlns:opds="$_opdsNs">');
    b.writeln('<id>urn:zlibx:${library ? 'library' : 'downloaded'}</id>');
    b.writeln('<title>zlibx — ${library ? 'Library' : 'Downloaded'}</title>');
    b.writeln('<updated>$updated</updated>');
    b.writeln('<author><name>zlibx</name></author>');
    b.writeln('<link rel="self" '
        'href="${escapeHtml(_href('/opds/${library ? 'library' : 'downloaded'}'))}" '
        'type="$_acqType"/>');
    b.writeln('<link rel="start" href="${escapeHtml(_href('/opds'))}" '
        'type="$_navType"/>');
    b.writeln('<link rel="up" href="${escapeHtml(_href('/opds'))}" '
        'type="$_navType"/>');
    if (library) {
      for (final e in snapshot.library) {
        final index = e.fileIndex;
        if (index == null) continue;
        b.writeln(_fileEntry(
          bookId: e.bookId ?? -index - 1,
          title: e.title,
          author: e.author,
          extension: e.extension,
          description: e.description,
          coverUrl: e.coverUrl,
          index: index,
          updated: updated,
        ));
      }
    } else {
      for (var i = 0; i < snapshot.files.length; i++) {
        final f = snapshot.files[i];
        b.writeln(_fileEntry(
          bookId: f.bookId,
          title: f.title,
          author: f.author,
          extension: f.extension,
          description: f.description,
          coverUrl: f.coverUrl,
          index: i,
          updated: updated,
        ));
      }
    }
    b.writeln('</feed>');
    return _xml(b.toString(), _acqType);
  }

  /// Search feed: same substring rule the HTML /search page uses.
  WebResponse searchFeed(WebSnapshot snapshot, String query, DateTime now) {
    final needle = query.trim().toLowerCase();
    final updated = _iso(now);
    final b = StringBuffer();
    b.writeln('<?xml version="1.0" encoding="UTF-8"?>');
    b.writeln('<feed xmlns="$_atomNs" xmlns:opds="$_opdsNs">');
    b.writeln('<id>urn:zlibx:search:${escapeHtml(needle)}</id>');
    b.writeln('<title>zlibx — Search</title>');
    b.writeln('<updated>$updated</updated>');
    b.writeln('<author><name>zlibx</name></author>');
    b.writeln('<link rel="self" '
        'href="${escapeHtml(_href('/opds/search', {'q': query}))}" '
        'type="$_acqType"/>');
    b.writeln('<link rel="start" href="${escapeHtml(_href('/opds'))}" '
        'type="$_navType"/>');
    if (needle.isNotEmpty) {
      bool hit(String s) => s.toLowerCase().contains(needle);
      final seen = <int>{};
      for (var i = 0; i < snapshot.files.length; i++) {
        final f = snapshot.files[i];
        if (hit(f.title) || hit(f.author)) {
          seen.add(i);
          b.writeln(_fileEntry(
            bookId: f.bookId,
            title: f.title,
            author: f.author,
            extension: f.extension,
            description: f.description,
            coverUrl: f.coverUrl,
            index: i,
            updated: updated,
          ));
        }
      }
      for (final e in snapshot.library) {
        final index = e.fileIndex;
        if (index == null || seen.contains(index)) continue;
        if (hit(e.title) || hit(e.author)) {
          b.writeln(_fileEntry(
            bookId: e.bookId ?? -index - 1,
            title: e.title,
            author: e.author,
            extension: e.extension,
            description: e.description,
            coverUrl: e.coverUrl,
            index: index,
            updated: updated,
          ));
        }
      }
    }
    b.writeln('</feed>');
    return _xml(b.toString(), _acqType);
  }

  String _navEntry({
    required String id,
    required String title,
    required String summary,
    required String href,
    required String type,
    required String updated,
  }) {
    return '<entry>'
        '<title>${escapeHtml(title)}</title>'
        '<id>$id</id>'
        '<updated>$updated</updated>'
        '<content type="text">${escapeHtml(summary)}</content>'
        '<link rel="subsection" href="${escapeHtml(href)}" type="$type"/>'
        '</entry>';
  }

  String _fileEntry({
    required int bookId,
    required String title,
    required String author,
    required String extension,
    required String? description,
    required String? coverUrl,
    required int index,
    required String updated,
  }) {
    final href = _href('/download/$index');
    final mime = _mimeFor(extension);
    final desc = description;
    final cover = coverUrl;
    final buf = StringBuffer('<entry>');
    buf.write('<title>${escapeHtml(title)}</title>');
    buf.write('<id>urn:zlibx:book:$bookId</id>');
    buf.write('<updated>$updated</updated>');
    buf.write('<author><name>${escapeHtml(author)}</name></author>');
    if (desc != null && desc.isNotEmpty) {
      buf.write('<content type="text">${escapeHtml(desc)}</content>');
    }
    if (cover != null && cover.isNotEmpty) {
      buf.write('<link rel="http://opds-spec.org/image" '
          'href="${escapeHtml(cover)}"/>');
      buf.write('<link rel="http://opds-spec.org/image/thumbnail" '
          'href="${escapeHtml(cover)}"/>');
    }
    buf.write('<link rel="http://opds-spec.org/acquisition" '
        'href="${escapeHtml(href)}" type="${escapeHtml(mime)}"/>');
    buf.write('</entry>');
    return buf.toString();
  }

  WebResponse _xml(String body, String contentType) {
    final bytes = utf8.encode(body);
    return WebResponse(
      status: HttpStatus.ok,
      headers: <String, String>{
        'Content-Type': contentType,
        'Content-Length': bytes.length.toString(),
        'Cache-Control': 'no-store',
      },
      body: Uint8List.fromList(bytes),
    );
  }

  static String _mimeFor(String extension) {
    switch (extension.toLowerCase()) {
      case 'epub':
        return 'application/epub+zip';
      case 'pdf':
        return 'application/pdf';
      case 'mobi':
        return 'application/x-mobipocket-ebook';
      case 'azw3':
      case 'azw':
        return 'application/vnd.amazon.ebook';
      case 'fb2':
        return 'application/x-fictionbook+xml';
      case 'cbz':
        return 'application/vnd.comicbook+zip';
      case 'txt':
        return 'text/plain; charset=utf-8';
      default:
        return 'application/octet-stream';
    }
  }
}
