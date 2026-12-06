// Answers HTTP requests for the LAN web service: routing, file
// serving (Range / ETag) and the zip packer. Holds no socket and
// never notifies listeners; the snapshot is passed per request, so a
// swapped snapshot never needs a new routes object. The resolved-path
// cache lives here and is cleared by the service when the snapshot
// is swapped or the server stops.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../../utils/diagnostics.dart';
import '../app_icon.dart';
import '../reader_formats.dart';
import '../streaming_zip.dart';
import '../txt_to_epub.dart';
import 'opds.dart';
import 'web_pages.dart';
import 'web_types.dart';
import '../web_reader_page.dart';

/// Answers HTTP requests for the web service. Pure apart from file
/// reads and TXT conversion, so it is unit-testable without any
/// socket. Holds the resolved-path cache; the service clears it when
/// the snapshot is swapped or the server stops.
class WebRoutes {
  final AssetLoader _loadAsset;
  final PathResolver _resolvePath;
  final TxtToEpub _txt;
  final WebPageRenderer _renderer;

  /// Resolved real paths by snapshot index. Resolving can be
  /// expensive — an orphaned file is MATERIALIZED (copied) through
  /// the SAF grant — and a reader that pages through a big book issues
  /// hundreds of Range requests, so the answer is remembered for the
  /// life of the snapshot (and re-checked with a cheap exists()).
  final Map<int, String> _pathCache = <int, String>{};

  WebRoutes({
    required AssetLoader loadAsset,
    required PathResolver resolvePath,
    required TxtToEpub txt,
    required WebPageRenderer renderer,
  }) : _loadAsset = loadAsset,
       _resolvePath = resolvePath,
       _txt = txt,
       _renderer = renderer;

  /// Forget resolved paths (called by the service when the snapshot
  /// is swapped or the server stops).
  void clearPathCache() => _pathCache.clear();

  /// Answer one HTTP request, as a [WebResponse] for the dispatcher to
  /// write. Pure apart from file reads and TXT conversion, so it
  /// is unit-testable without any socket. [path] is the percent-
  /// decoded request path (query string already stripped);
  /// [query] is the decoded query string, used by /search;
  /// [headers] may use any casing (only `range` is read); keys are
  /// normalised to lowercase on entry. [snapshot] is the frozen book
  /// list the routes read; [onRequestDownload] answers
  /// /request-download (null degrades that route to an explanatory
  /// page). [remoteAddress] is the peer the socket saw and
  /// [accessToken] the current one-time token: both feed the access
  /// gate (private peer, IP-literal Host, token) — see [_gate]. A
  /// null peer or token fails closed.
  Future<WebResponse> handleRequest({
    required String method,
    required String path,
    Map<String, String> query = const <String, String>{},
    Map<String, String> headers = const <String, String>{},
    required WebSnapshot snapshot,
    RequestDownloadHandler? onRequestDownload,
    InternetAddress? remoteAddress,
    String? accessToken,
  }) async {
    try {
      // Header names are case-insensitive: the dispatcher already
      // lowercases them, but a direct caller (tests, future
      // transports) may pass 'Range'. Normalise once so `range` is
      // always found.
      final lowerHeaders = <String, String>{
        for (final entry in headers.entries)
          entry.key.toLowerCase(): entry.value,
      };
      // Every route — icons included — passes the access gate first:
      // a public-network peer, a domain Host, or a missing token is
      // refused before any routing or file access happens.
      final gated = _gate(
        path: path,
        query: query,
        headers: lowerHeaders,
        remoteAddress: remoteAddress,
        accessToken: accessToken,
      );
      if (gated != null) return gated;
      final normalizedMethod = method.toUpperCase();
      if (normalizedMethod != 'GET' && normalizedMethod != 'HEAD') {
        return WebResponse.plain(HttpStatus.methodNotAllowed, 'Method Not Allowed');
      }
      final segments = path
          .split('/')
          .where((s) => s.isNotEmpty)
          .toList(growable: false);
      // List pages (/ and /search) get a PC or mobile shell: the
      // layout is forced by ?layout=, else the User-Agent decides.
      final layout = detectWebLayout(query: query, headers: lowerHeaders);
      final theme = detectWebTheme(query);
      if (segments.isEmpty) {
        return WebResponse.html(HttpStatus.ok, _renderer.homePage(snapshot, layout, theme));
      }
      switch (segments.first) {
        case 'zip':
          return _zipRoute(snapshot, segments);
        case 'request-download':
          return _requestDownloadRoute(
            segments,
            lowerHeaders,
            onRequestDownload,
          );
        case 'icon.png':
        case 'favicon.ico':
          return _iconRoute();
        case 'opds':
          return _opdsRoute(
            snapshot,
            segments,
            query,
            lowerHeaders,
            accessToken,
          );
        case 'download':
          return _downloadRoute(
            snapshot,
            segments,
            lowerHeaders['range'],
            lowerHeaders['if-range'],
          );
        case 'read':
          return _readRoute(snapshot, segments);
        case 'book':
          return _bookRoute(
            snapshot,
            segments,
            lowerHeaders['range'],
            lowerHeaders['if-range'],
          );
        case 'reader-assets':
          return _assetRoute(segments);
        case 'search':
          return _searchRoute(snapshot, query, layout, theme);
        default:
          return _notFound();
      }
    } catch (error) {
      logIgnored('web_service', error);
      return WebResponse.plain(
        HttpStatus.internalServerError,
        'Internal Server Error',
      );
    }
  }

  /// The access gate: private peer, IP-literal Host, access token.
  /// Returns null when the request may proceed, else the refusal.
  ///
  /// The service listens on 0.0.0.0 with no authentication of its
  /// own, so the gate is the only thing standing between the book
  /// shelf and anyone on the same network — a café or hotel Wi-Fi
  /// included. Order is deliberate: peer first (a public-network
  /// request is refused whatever else it carries), then Host (a
  /// domain Host is a DNS-rebinding probe), then the token.
  ///
  /// The token arrives either as the `zlibx_t` cookie or as the `t`
  /// query parameter. A query token that checks out sets the cookie
  /// and 302s to the same URL without `t`, so the token never stays
  /// in history or Referer headers. The token itself is never
  /// written to any log or any response body.
  WebResponse? _gate({
    required String path,
    required Map<String, String> query,
    required Map<String, String> headers,
    required InternetAddress? remoteAddress,
    required String? accessToken,
  }) {
    if (remoteAddress == null || !_isPrivatePeer(remoteAddress)) {
      return WebResponse.plain(HttpStatus.forbidden, 'Forbidden');
    }
    if (_hostIp(headers['host']) == null) {
      return WebResponse.plain(HttpStatus.badRequest, 'Bad Request');
    }
    if (accessToken != null && accessToken.isNotEmpty) {
      if (_tokenMatches(_cookieToken(headers['cookie']), accessToken)) {
        return null;
      }
      final queryToken = query['t'];
      if (queryToken != null && _constantTimeEquals(queryToken, accessToken)) {
        // OPDS clients (KOReader, Readest, ...) address the catalog by
        // URL and do not reliably persist cookies, so a valid query
        // token passes straight through on the OPDS surface instead of
        // the 302-to-cookie dance used for the HTML pages. Still gated
        // by private peer + IP-literal Host + the token itself.
        if (_isOpdsPath(path)) return null;
        final rest = <String, String>{
          for (final entry in query.entries)
            if (entry.key != 't') entry.key: entry.value,
        };
        final target = rest.isEmpty
            ? path
            : Uri(path: path, queryParameters: rest).toString();
        return WebResponse.redirect(
          target,
          setCookie:
              'zlibx_t=$accessToken; HttpOnly; SameSite=Strict; Path=/',
        );
      }
    }
    return WebResponse.plain(
      HttpStatus.unauthorized,
      _renderer.strings.unauthorized,
    );
  }

  /// Constant-time string comparison, so a wrong token takes the
  /// same time whatever its prefix shares with the real one.
  static bool _constantTimeEquals(String a, String b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }

  /// True when [token] is a presented token equal to the expected
  /// one; a missing or empty presentation never matches.
  static bool _tokenMatches(String? token, String expected) {
    return token != null &&
        token.isNotEmpty &&
        _constantTimeEquals(token, expected);
  }

  /// The `zlibx_t` value out of a Cookie header, or null when the
  /// cookie is absent. Values are trimmed; a quoted value is
  /// unquoted (browsers do not quote it, but be liberal).
  static String? _cookieToken(String? cookieHeader) {
    if (cookieHeader == null) return null;
    for (final part in cookieHeader.split(';')) {
      final pair = part.trim();
      if (!pair.startsWith('zlibx_t=')) continue;
      var value = pair.substring('zlibx_t='.length).trim();
      if (value.length >= 2 &&
          value.startsWith('"') &&
          value.endsWith('"')) {
        value = value.substring(1, value.length - 1);
      }
      return value;
    }
    return null;
  }

  /// True for peers on a private network: loopback, link-local and
  /// RFC1918 for IPv4; loopback, link-local and unique-local (ULA)
  /// for IPv6. Anything else — a public address, a multicast
  /// address, or no peer at all — is not private.
  static bool _isPrivatePeer(InternetAddress address) {
    if (address.isLoopback || address.isLinkLocal) return true;
    final bytes = address.rawAddress;
    if (bytes.length == 4) {
      return bytes[0] == 10 ||
          (bytes[0] == 172 && bytes[1] >= 16 && bytes[1] <= 31) ||
          (bytes[0] == 192 && bytes[1] == 168);
    }
    if (bytes.length == 16) {
      // ULA fc00::/7: first byte 0xfc or 0xfd.
      return bytes[0] == 0xfc || bytes[0] == 0xfd;
    }
    return false;
  }

  /// The Host header's IP literal, or null when the Host is missing,
  /// empty, or a domain name. A port suffix is stripped first:
  /// "192.168.1.5:8080" and "[::1]:8080" both parse; "evil.example"
  /// and "evil.example:8080" do not. A bare IPv6 literal without
  /// brackets also parses.
  static String? _hostIp(String? host) {
    if (host == null) return null;
    final value = host.trim();
    if (value.isEmpty) return null;
    if (value.startsWith('[')) {
      final end = value.indexOf(']');
      if (end < 0) return null;
      final literal = value.substring(1, end);
      return InternetAddress.tryParse(literal) != null ? literal : null;
    }
    if (InternetAddress.tryParse(value) != null) return value;
    final colon = value.lastIndexOf(':');
    if (colon > 0) {
      final candidate = value.substring(0, colon);
      if (InternetAddress.tryParse(candidate) != null) return candidate;
    }
    return null;
  }

  /// Response headers for the reader surface (/read and
  /// /reader-assets). Conservative on purpose: they block plugin
  /// objects, cross-origin framing and MIME sniffing without
  /// touching script loading, so the reader's own scripts keep
  /// working. Book-content scripts are stopped separately — the
  /// boot script refuses them and the vendored loader injects a
  /// script-src 'none' meta into each book document.
  static const Map<String, String> _readerSecurityHeaders =
      <String, String>{
        'X-Content-Type-Options': 'nosniff',
        'Referrer-Policy': 'no-referrer',
        'Content-Security-Policy':
            "object-src 'none'; base-uri 'none'; frame-ancestors 'self'",
      };

  /// Strict index parse: digits only, within the snapshot's files.
  int? _fileIndex(WebSnapshot snapshot, List<String> segments) {
    if (segments.length != 2) return null;
    final raw = segments[1];
    if (!RegExp(r'^\d{1,9}$').hasMatch(raw)) return null;
    final index = int.parse(raw);
    return index < snapshot.files.length ? index : null;
  }

  WebResponse _notFound() =>
      WebResponse.html(HttpStatus.notFound, _renderer.messagePage(_renderer.strings.notFound));

  /// True for paths served to OPDS clients (see [OpdsCatalog]). A
  /// valid query token is passed through directly on these paths so
  /// catalog URLs stay self-contained.
  static bool _isOpdsPath(String path) =>
      path == '/opds' ||
      path.startsWith('/opds/') ||
      path.startsWith('/download/');

  /// OPDS catalog routes: /opds (navigation), /opds/downloaded,
  /// /opds/library and /opds/search?q=. See [OpdsCatalog].
  WebResponse _opdsRoute(
    WebSnapshot snapshot,
    List<String> s,
    Map<String, String> query,
    Map<String, String> headers,
    String? accessToken,
  ) {
    final host = (headers['host'] ?? '').trim();
    if (host.isEmpty) return _notFound();
    final catalog = OpdsCatalog(baseUrl: 'http://$host', token: accessToken);
    final now = DateTime.now().toUtc();
    if (s.length == 1) return catalog.navigationFeed(snapshot, now);
    switch (s[1]) {
      case 'downloaded':
        return catalog.acquisitionFeed(snapshot, now, library: false);
      case 'library':
        return catalog.acquisitionFeed(snapshot, now, library: true);
      case 'search':
        return catalog.searchFeed(snapshot, query['q'] ?? '', now);
      default:
        return _notFound();
    }
  }


  /// Zip download (item 2): /zip/all packs every downloaded book.
  /// The archive is generated on the fly ([StreamingZip]): books are
  /// read from disk chunk by chunk straight into the socket, stored
  /// uncompressed (they are already compressed formats), and the exact
  /// length is known up front so the browser shows real progress.
  /// Memory use stays flat however big the library is.
  Future<WebResponse> _zipRoute(WebSnapshot snapshot, List<String> s) async {
    List<int> indices;
    String zipName;
    if (s.length == 2 && s[1] == 'all') {
      indices = [for (var i = 0; i < snapshot.files.length; i++) i];
      zipName = 'downloaded-books.zip';
    } else {
      return _notFound();
    }
    if (indices.isEmpty) {
      return WebResponse.html(
        HttpStatus.ok,
        _renderer.messagePage(_renderer.strings.zipEmpty),
      );
    }
    final plan = <ZipPlanEntry>[];
    final usedNames = <String>{};
    for (final index in indices) {
      final file = await _fileFor(snapshot, index);
      if (file == null) continue;
      final entry = snapshot.files[index];
      final stat = await file.stat();
      var name = _zipEntryName(entry);
      var n = 2;
      while (usedNames.contains(name)) {
        name = _zipEntryName(entry, suffix: n);
        n++;
      }
      usedNames.add(name);
      plan.add(
        ZipPlanEntry(
          name: name,
          path: file.path,
          size: stat.size,
          modified: stat.modified,
        ),
      );
    }
    if (plan.isEmpty) {
      return WebResponse.html(
        HttpStatus.ok,
        _renderer.messagePage(_renderer.strings.zipEmpty),
      );
    }
    final zip = StreamingZip(plan);
    return WebResponse(
      status: HttpStatus.ok,
      headers: <String, String>{
        'Content-Type': 'application/zip',
        'Content-Length': zip.length.toString(),
        'Content-Disposition': _contentDisposition(zipName),
      },
      bodyStream: zip.stream,
    );
  }

  /// A safe, unique file name inside the zip: "Title - Author.ext"
  /// with path-unsafe characters replaced.
  String _zipEntryName(WebFile f, {int? suffix}) {
    final base = [
      f.title,
      if (f.author.isNotEmpty) f.author,
    ].join(' - ').replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
    final ext = f.extension.isNotEmpty ? '.${f.extension}' : '';
    final stem = base.isEmpty ? 'book' : base;
    return suffix == null ? '$stem$ext' : '$stem ($suffix)$ext';
  }

  /// Web-triggered download (item 3): `/request-download/<bookId>`.
  /// Hands the book to the screen's downloader and answers with a
  /// confirmation page. The snapshot is frozen at start, so a book
  /// downloaded this way only shows up after the service restarts —
  /// the confirmation says so.
  Future<WebResponse> _requestDownloadRoute(
    List<String> s,
    Map<String, String> headers,
    RequestDownloadHandler? onRequestDownload,
  ) async {
    final referer = headers["referer"];
    final host = headers["host"];
    if (s.length != 2 || !RegExp(r'^\d{1,9}$').hasMatch(s[1])) {
      return _notFound();
    }
    final handler = onRequestDownload;
    if (handler == null) {
      return WebResponse.html(
        HttpStatus.ok,
        _renderer.messagePage('下载功能当前不可用，请在手机上直接下载。'),
      );
    }
    final bookId = int.parse(s[1]);
    WebDownloadRequest outcome;
    try {
      outcome = await handler(bookId);
    } catch (error) {
      logIgnored('web_service', error);
      return WebResponse.plain(HttpStatus.internalServerError, 'Internal Server Error');
    }
    // 确认页只停留 2 秒就 meta refresh 回点击所在的页面：用户点完
    // "下载到手机"继续浏览/阅读/再点别的下载，下载在手机后台跑，
    // 首页的 pending 自动刷新（见 _homePage）负责把完成的新书带进
    // 列表。
    final backTo = _returnHeadExtra(referer, host);
    switch (outcome) {
      case WebDownloadRequest.started:
        return WebResponse.html(
          HttpStatus.ok,
          _renderer.messagePage(_renderer.strings.downloadStarted, headExtra: backTo),
        );
      case WebDownloadRequest.alreadyDownloaded:
        return WebResponse.html(
          HttpStatus.ok,
          _renderer.messagePage(_renderer.strings.alreadyDownloaded, headExtra: backTo),
        );
      case WebDownloadRequest.alreadyDownloading:
        return WebResponse.html(
          HttpStatus.ok,
          _renderer.messagePage(_renderer.strings.alreadyDownloading, headExtra: backTo),
        );
      case WebDownloadRequest.notFound:
        return _notFound();
    }
  }

  /// meta refresh 回到点击来源页：只接受与请求 Host 同源的 Referer
  /// （防开放跳转），拿不到或不同源就回首页。S-6：来源路径先过
  /// 滤——以 `/` 开头就是 `//host` 形式的协议相对跳转，含空白、
  /// 引号、尖括号或反斜杠的也不是合法路径，都回首页；其余做 HTML
  /// 转义后再拼进 refresh，避免 Referer 里的引号跳出属性。
  String _returnHeadExtra(String? referer, String? host) {
    final ref = (referer ?? "").trim();
    final origin = host == null || host.isEmpty ? "" : "http://$host/";
    if (origin.isNotEmpty && ref.startsWith(origin)) {
      final path = ref.substring(origin.length);
      if (path.startsWith('/') || path.contains(RegExp(r'[\s"<>\\]'))) {
        return '<meta http-equiv="refresh" content="2; url=/">';
      }
      return '<meta http-equiv="refresh" content="2; url=/${escapeHtml(path)}">';
    }
    return '<meta http-equiv="refresh" content="2; url=/">';
  }

  /// The app icon (item 8): /icon.png and /favicon.ico serve the
  /// same bytes, so "add to home screen" gets an icon. The icon is
  /// embedded as a base64 constant (see app_icon.dart) rather than
  /// a Flutter asset, because the push tooling only carries UTF-8
  /// text files — the bytes are the launcher icon's, unchanged.
  WebResponse _iconRoute() {
    final bytes = base64Decode(kAppIconBase64);
    return WebResponse(
      status: HttpStatus.ok,
      headers: <String, String>{
        'Content-Type': 'image/png',
        'Content-Length': bytes.length.toString(),
      },
      body: Uint8List.fromList(bytes),
    );
  }

  /// Search downloaded books and the library by a title/author
  /// substring (case-insensitive). A library row that points at a
  /// downloaded file already in the results is not listed twice.
  /// Renders the same book cards as the home page; an empty query
  /// shows the empty state.
  WebResponse _searchRoute(
    WebSnapshot snapshot,
    Map<String, String> query,
    WebLayout layout,
    WebTheme theme,
  ) {
    final q = (query['q'] ?? '').trim();
    final needle = q.toLowerCase();
    bool hit(String s) => s.toLowerCase().contains(needle);
    final cards = <String>[];
    final matchedFiles = <int>{};
    if (needle.isNotEmpty) {
      for (var i = 0; i < snapshot.files.length; i++) {
        final f = snapshot.files[i];
        if (hit(f.title) || hit(f.author)) {
          matchedFiles.add(i);
          cards.add(_renderer.bookCard(_renderer.entryFromFile(snapshot, i)));
        }
      }
      for (final e in snapshot.library) {
        if ((hit(e.title) || hit(e.author)) &&
            (e.fileIndex == null || !matchedFiles.contains(e.fileIndex))) {
          cards.add(_renderer.bookCard(e, library: true));
        }
      }
    }
    return WebResponse.html(HttpStatus.ok, _renderer.searchPage(q, cards, layout, theme));
  }

  Future<File?> _fileFor(WebSnapshot snapshot, int index) async {
    final cached = _pathCache[index];
    if (cached != null) {
      final known = File(cached);
      if (await known.exists()) return known;
      _pathCache.remove(index);
    }
    final path = await _resolvePath(snapshot.files[index].location);
    if (path == null) return null;
    final file = File(path);
    if (!await file.exists()) return null;
    _pathCache[index] = path;
    return file;
  }

  Future<WebResponse> _downloadRoute(
    WebSnapshot snapshot,
    List<String> s,
    String? rangeHeader,
    String? ifRange,
  ) async {
    final index = _fileIndex(snapshot, s);
    if (index == null) return _notFound();
    final file = await _fileFor(snapshot, index);
    if (file == null) return _notFound();
    return _sendFile(
      file,
      contentType: _mimeFor(snapshot.files[index].extension),
      downloadName: p.basename(file.path),
      rangeHeader: rangeHeader,
      ifRange: ifRange,
    );
  }

  Future<WebResponse> _readRoute(WebSnapshot snapshot, List<String> s) async {
    final index = _fileIndex(snapshot, s);
    if (index == null) return _notFound();
    final entry = snapshot.files[index];
    if (!isReadableExtension(entry.extension)) return _notFound();
    final file = await _fileFor(snapshot, index);
    if (file == null) return _notFound();

    if (entry.extension.toLowerCase() == 'txt') {
      // Convert up front so a failure becomes a readable page here
      // rather than a broken reader; /book then hits the cache.
      try {
        await _txt.epubFileFor(file.path, title: entry.title);
      } on TxtConvertException {
        return WebResponse.html(
          HttpStatus.unprocessableEntity,
          _renderer.messagePage(_renderer.strings.convertFailed),
        );
      }
    }
    return WebResponse.html(
      HttpStatus.ok,
      buildReaderPage(
        index: index,
        title: entry.title,
        bookKey: fnv1a64Hex(entry.location),
      ),
      extraHeaders: _readerSecurityHeaders,
    );
  }

  Future<WebResponse> _bookRoute(
    WebSnapshot snapshot,
    List<String> s,
    String? rangeHeader,
    String? ifRange,
  ) async {
    final index = _fileIndex(snapshot, s);
    if (index == null) return _notFound();
    final entry = snapshot.files[index];
    if (!isReadableExtension(entry.extension) &&
        !isPdfExtension(entry.extension)) {
      return _notFound();
    }
    final file = await _fileFor(snapshot, index);
    if (file == null) return _notFound();

    final ext = entry.extension.toLowerCase();
    if (ext == 'txt') {
      // Served from the converter's cache FILE (streamed, Range-able):
      // a converted novel can be tens of MB and the reader page pages
      // through it with Range requests.
      final File epub;
      try {
        epub = await _txt.epubFileFor(file.path, title: entry.title);
      } on TxtConvertException {
        return WebResponse.plain(HttpStatus.unprocessableEntity, 'convert failed');
      }
      return _sendFile(
        epub,
        contentType: 'application/epub+zip',
        downloadName: null,
        rangeHeader: rangeHeader,
        ifRange: ifRange,
        extraHeaders: const <String, String>{'X-Book-Name': 'book.epub'},
      );
    }
    return _sendFile(
      file,
      contentType: _mimeFor(ext),
      downloadName: null,
      rangeHeader: rangeHeader,
      ifRange: ifRange,
      extraHeaders: <String, String>{'X-Book-Name': 'book.$ext'},
    );
  }

  Future<WebResponse> _assetRoute(List<String> s) async {
    final name = s.sublist(1).join('/');
    if (!kReaderAssetWhitelist.contains(name)) return _notFound();
    final bytes = await _loadAsset('assets/web-reader/$name');
    if (bytes == null) return _notFound();
    return WebResponse(
      status: HttpStatus.ok,
      headers: <String, String>{
        'Content-Type': 'text/javascript; charset=utf-8',
        'Content-Length': bytes.length.toString(),
        // ~200 KB of reader JS; no need to re-fetch it (one TCP
        // connection per file, no keep-alive) on every book open.
        'Cache-Control': 'public, max-age=600',
        ..._readerSecurityHeaders,
      },
      body: Uint8List.fromList(bytes),
    );
  }

  /// Describe [file] for the dispatcher to stream straight from disk
  /// (never copied to a cache first). Supports a single
  /// `Range: bytes=a-b` so interrupted downloads can resume.
  ///
  /// The response carries a strong `ETag` (size + mtime) and
  /// `Last-Modified`. Browsers (Chrome / Edge / Firefox) only resume
  /// an interrupted download when the server offers a validator they
  /// can send back in `If-Range`; without one a half-finished
  /// multi-hundred-MB download restarts from zero. A request whose
  /// `If-Range` no longer matches (the file was replaced) gets the
  /// whole file with 200 instead of a splice of two different files.
  ///
  /// [extraHeaders] are extra response headers (e.g. X-Book-Name);
  /// [rangeHeader] / [ifRange] are the request's `Range` / `If-Range`.
  Future<WebResponse> _sendFile(
    File file, {
    required String contentType,
    String? downloadName,
    String? rangeHeader,
    String? ifRange,
    Map<String, String> extraHeaders = const <String, String>{},
  }) async {
    final stat = await file.stat();
    final length = stat.size;
    final etag =
        '"${length.toRadixString(16)}-'
        '${stat.modified.millisecondsSinceEpoch.toRadixString(16)}"';
    final lastModified = HttpDate.format(stat.modified.toUtc());
    var start = 0;
    var end = length - 1;
    var status = HttpStatus.ok;

    var rangeAllowed = rangeHeader != null;
    final validator = ifRange?.trim();
    if (rangeAllowed && validator != null && validator.isNotEmpty) {
      // A weak validator (W/"...") never matches for If-Range.
      rangeAllowed = validator.startsWith('"')
          ? validator == etag
          : validator == lastModified;
    }

    if (rangeAllowed) {
      final match = RegExp(
        r'^bytes=(\d*)-(\d*)$',
      ).firstMatch(rangeHeader!.trim());
      if (match != null && (match[1]!.isNotEmpty || match[2]!.isNotEmpty)) {
        if (match[1]!.isEmpty) {
          final suffix = int.tryParse(match[2]!) ?? 0;
          start = (length - suffix).clamp(0, length).toInt();
        } else {
          start = int.tryParse(match[1]!) ?? length;
          if (match[2]!.isNotEmpty) end = int.tryParse(match[2]!) ?? end;
        }
        if (end > length - 1) end = length - 1;
        if (start > end || start >= length) {
          return WebResponse(
            status: HttpStatus.requestedRangeNotSatisfiable,
            headers: <String, String>{
              'Content-Range': 'bytes */$length',
              'Content-Length': '0',
            },
          );
        }
        status = HttpStatus.partialContent;
      }
    }

    final count = length == 0 ? 0 : end - start + 1;
    final headers = <String, String>{
      'Content-Type': contentType,
      'Accept-Ranges': 'bytes',
      'Content-Length': count.toString(),
      'ETag': etag,
      'Last-Modified': lastModified,
      ...extraHeaders,
    };
    if (status == HttpStatus.partialContent) {
      headers['Content-Range'] = 'bytes $start-$end/$length';
    }
    if (downloadName != null) {
      headers['Content-Disposition'] = _contentDisposition(downloadName);
    }
    if (count == 0) {
      return WebResponse(status: status, headers: headers, body: Uint8List(0));
    }
    return WebResponse(
      status: status,
      headers: headers,
      filePath: file.path,
      fileStart: start,
      fileEnd: end,
    );
  }

  static String _contentDisposition(String name) {
    final ascii = name.replaceAll(RegExp(r'[^\x20-\x7E]'), '_').replaceAll(
      RegExp(r'["\\]'),
      '_',
    );
    return 'attachment; filename="$ascii"; '
        "filename*=UTF-8''${Uri.encodeComponent(name)}";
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
