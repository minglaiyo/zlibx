import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:zlibx/services/web/opds.dart';
import 'package:zlibx/services/web/web_types.dart';

WebSnapshot _snapshot() => WebSnapshot(
      files: const <WebFile>[
        WebFile(
          bookId: 1,
          title: 'Dune & <Messiah>',
          author: 'Frank Herbert',
          extension: 'epub',
          location: '/books/dune.epub',
          description: 'A desert planet.',
        ),
      ],
      library: const <WebEntry>[
        WebEntry(
          bookId: 1,
          title: 'Dune & <Messiah>',
          author: 'Frank Herbert',
          extension: 'epub',
          fileIndex: 0,
        ),
        WebEntry(
          bookId: 2,
          title: 'Not downloaded',
          author: 'Nobody',
          extension: 'pdf',
          fileIndex: null,
        ),
      ],
    );

String _body(WebResponse r) => utf8.decode(r.body!);

void main() {
  final now = DateTime.utc(2026, 12, 6);

  test('navigation feed lists both sections and carries the token', () {
    final r = OpdsCatalog(baseUrl: 'http://192.168.1.5:8080', token: 'tok')
        .navigationFeed(_snapshot(), now);
    expect(r.status, 200);
    expect(r.headers['Content-Type'], contains('kind=navigation'));
    final b = _body(r);
    expect(b, contains('<feed xmlns="http://www.w3.org/2005/Atom"'));
    expect(b, contains('/opds/downloaded?t=tok'));
    expect(b, contains('/opds/library?t=tok'));
    // The OpenSearch template placeholder must stay literal: Uri
    // would percent-encode the braces and clients would not
    // recognise the search template.
    expect(b, contains('{searchTerms}'));
    expect(b, isNot(contains('%7BsearchTerms%7D')));
  });

  test('downloaded feed offers an acquisition link per file', () {
    final r = OpdsCatalog(baseUrl: 'http://h:8080', token: 'tok')
        .acquisitionFeed(_snapshot(), now, library: false);
    final b = _body(r);
    expect(r.headers['Content-Type'], contains('kind=acquisition'));
    expect(b, contains('/download/0?t=tok'));
    expect(b, contains('http://opds-spec.org/acquisition'));
    // XML escaping applied to the title.
    expect(b, contains('Dune &amp; &lt;Messiah&gt;'));
  });

  test('library feed skips rows with no local file', () {
    final b = _body(OpdsCatalog(baseUrl: 'http://h:8080', token: 'tok')
        .acquisitionFeed(_snapshot(), now, library: true));
    expect(b, contains('/download/0'));
    expect(b, isNot(contains('Not downloaded')));
  });

  test('search feed filters by title/author substring', () {
    final b = _body(OpdsCatalog(baseUrl: 'http://h:8080', token: 'tok')
        .searchFeed(_snapshot(), 'herbert', now));
    expect(b, contains('Dune'));
  });
}
