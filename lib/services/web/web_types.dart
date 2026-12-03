// Types and data models for the LAN web service: layout/theme
// detection, formatting helpers, the frozen snapshot, page strings
// and palette, the response descriptor, and the service-level
// typedefs and exceptions. Pure data — no socket, no ChangeNotifier,
// no file access. Imported (and re-exported) by web_service.dart.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:olib_api_plugin/olib_api_plugin.dart';
import 'package:path/path.dart' as p;

import '../../providers/download_task.dart';

/// The fixed port. See the lifecycle notes above.
const int kWebServicePort = 8080;

/// Which page shell a list page (/ and /search) is served with.
enum WebLayout {
  /// Full-width main area, poem on top.
  pc,

  /// Single column: stacked card rows, same header arrangement.
  mobile,
}

/// Pick the shell for a request: `?layout=pc|mobile` forces one
/// (handy for testing both shells from one device; any other value
/// falls back to the User-Agent), otherwise a mobile User-Agent
/// (Mobile / Android / iPhone / iPad / iPod / Windows Phone,
/// case-insensitive) means mobile, anything else PC.
WebLayout detectWebLayout({
  required Map<String, String> query,
  required Map<String, String> headers,
}) {
  final forced = (query['layout'] ?? '').toLowerCase();
  if (forced == 'pc') return WebLayout.pc;
  if (forced == 'mobile') return WebLayout.mobile;
  final ua = (headers['user-agent'] ?? '').toLowerCase();
  const mobileTokens = <String>[
    'mobile',
    'android',
    'iphone',
    'ipad',
    'ipod',
    'windows phone',
  ];
  if (mobileTokens.any(ua.contains)) return WebLayout.mobile;
  return WebLayout.pc;
}

/// Colour scheme of a list page. [auto] follows the system
/// (`prefers-color-scheme`); [light] / [dark] are forced by `?theme=`.
enum WebTheme { auto, light, dark }

/// `?theme=light|dark` forces one scheme (the page then carries a
/// `theme-light` / `theme-dark` class on `<body>`); any other value
/// falls back to [WebTheme.auto], i.e. the system setting.
WebTheme detectWebTheme(Map<String, String> query) {
  final forced = (query['theme'] ?? '').toLowerCase();
  if (forced == 'light') return WebTheme.light;
  if (forced == 'dark') return WebTheme.dark;
  return WebTheme.auto;
}

/// Format a byte count as "12.3 MB" (one decimal; B/KB/MB/GB).
String formatFileSize(int bytes) {
  if (bytes < 1024) return '$bytes B';
  const units = <String>['KB', 'MB', 'GB'];
  var value = bytes / 1024.0;
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  return '${value.toStringAsFixed(1)} ${units[unit]}';
}

/// Truncate a description to about two lines on a card (rune-safe).
/// Longer text gets an ellipsis; the CSS line-clamp is a second net.
String truncateDescription(String s, {int maxRunes = 120}) {
  if (s.runes.length <= maxRunes) return s;
  return '${String.fromCharCodes(s.runes.take(maxRunes))}…';
}

/// Strip HTML tags and decode entities from a server-supplied
/// description, so raw `<p>` markup never shows up on a card.
/// Tags are replaced with a space first (a block boundary stays a
/// word boundary), entities decoded after, so a literal `&lt;p&gt;`
/// in the text is not mistaken for a tag; the result is collapsed
/// to single spaces and trimmed. `&amp;` decodes last so `&amp;lt;`
/// stays the literal text `&lt;` instead of `<`.
String stripHtml(String s) {
  var text = s.replaceAll(RegExp(r'<[^>]*>'), ' ');
  text = text.replaceAllMapped(RegExp(r'&#(\d+);'), (m) {
    final code = int.tryParse(m[1]!);
    if (code == null || code < 0 || code > 0x10FFFF) return m[0]!;
    return String.fromCharCode(code);
  });
  text = text.replaceAllMapped(RegExp(r'&#[xX]([0-9a-fA-F]+);'), (m) {
    final code = int.tryParse(m[1]!, radix: 16);
    if (code == null || code < 0 || code > 0x10FFFF) return m[0]!;
    return String.fromCharCode(code);
  });
  text = text
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'")
      .replaceAll('&amp;', '&');
  return text.replaceAll(RegExp(r'\s+'), ' ').trim();
}


// ───────────────────────── Snapshot ─────────────────────────

/// One downloaded file that can be served.
class WebFile {
  /// The Z-Library book id (used by the zip routes).
  final int bookId;
  final String title;
  final String author;
  final String extension;

  /// Remote cover URL (Z-Library), if the book has one. The browser
  /// loads it directly; a missing cover gets a first-letter tile.
  final String? coverUrl;

  /// Human-readable file size ("12.3 MB"), or null when unknown.
  final String? sizeLabel;

  /// The book's synopsis, if Z-Library has one.
  final String? description;

  /// Stored location: a plain path or a MediaStore content:// URI.
  final String location;

  const WebFile({
    required this.bookId,
    required this.title,
    required this.author,
    required this.extension,
    this.coverUrl,
    this.sizeLabel,
    this.description,
    required this.location,
  });
}

/// One row in a list. [fileIndex] is the index into
/// [WebSnapshot.files] when the book is on this phone, else null (the
/// row is information only).
class WebEntry {
  /// The Z-Library book id, when known (used by the
  /// web-triggered download). Null only for rows built without a Book.
  final int? bookId;
  final String title;
  final String author;
  final String extension;

  /// Remote cover URL (Z-Library), if the book has one.
  final String? coverUrl;
  final int? fileIndex;

  /// Human-readable file size, when the book is downloaded.
  final String? sizeLabel;

  /// The book's synopsis, if Z-Library has one.
  final String? description;

  /// True when a download task exists for this book but has not
  /// finished (downloading / queued / paused): the web page shows
  /// "downloading" instead of offering to start another one.
  final bool downloadPending;

  const WebEntry({
    this.bookId,
    required this.title,
    required this.author,
    required this.extension,
    this.coverUrl,
    this.fileIndex,
    this.sizeLabel,
    this.description,
    this.downloadPending = false,
  });
}

/// Everything the web pages show, frozen when the service starts.
class WebSnapshot {
  final List<WebFile> files;
  final List<WebEntry> library;

  /// Book ids with a download task that has not finished
  /// (downloading / queued / paused). The web page shows
  /// "downloading" for these instead of offering to start another.
  final Set<int> pendingBookIds;

  const WebSnapshot({
    this.files = const <WebFile>[],
    this.library = const <WebEntry>[],
    this.pendingBookIds = const <int>{},
  });

  /// The two counts shown in settings.
  int get downloadedCount => files.length;
  int get libraryCount => library.length;

  /// The index of a downloaded file by its book id, or null.
  int? fileIndexForBookId(int bookId) {
    for (var i = 0; i < files.length; i++) {
      if (files[i].bookId == bookId) return i;
    }
    return null;
  }

  /// Build the snapshot from app data.
  ///
  /// * [tasks]: the download list; only completed tasks whose file
  ///   still exists are served.
  /// * [saved]: the shelf (收藏). A saved book that is also downloaded
  ///   gets the download link.
  factory WebSnapshot.build({
    required List<DownloadTask> tasks,
    required List<Book> saved,
  }) {
    final files = <WebFile>[];
    final indexById = <String, int>{};
    final pendingBookIds = <int>{
      for (final task in tasks)
        if (task.status == DownloadStatus.downloading ||
            task.status == DownloadStatus.pending ||
            task.status == DownloadStatus.paused)
          task.book.id,
    };
    for (final task in tasks) {
      final location = task.filePath;
      if (task.status != DownloadStatus.completed ||
          task.missingFile ||
          location == null ||
          location.isEmpty) {
        continue;
      }
      if (indexById.containsKey(task.id)) continue;
      final ext = _extensionOf(task.book.extension, location);
      indexById[task.id] = files.length;
      files.add(
        WebFile(
          bookId: task.book.id,
          title: task.book.title,
          author: task.book.author ?? '',
          extension: ext,
          coverUrl: task.book.cover,
          sizeLabel: _sizeLabelFor(task),
          description: task.book.description,
          location: location,
        ),
      );
    }

    WebEntry entryFor(Book book) {
      final index = indexById['${book.id}'];
      return WebEntry(
        bookId: book.id,
        title: book.title,
        author: book.author ?? '',
        extension: index != null
            ? files[index].extension
            : (book.extension ?? '').toLowerCase(),
        coverUrl: book.cover,
        fileIndex: index,
        sizeLabel: index != null ? files[index].sizeLabel : null,
        description: book.description,
        downloadPending:
            index == null && pendingBookIds.contains(book.id),
      );
    }

    return WebSnapshot(
      files: files,
      library: [for (final book in saved) entryFor(book)],
      pendingBookIds: pendingBookIds,
    );
  }

  /// Human-readable size for a downloaded file: the task's own
  /// byte count first (the real file size), then the book's
  /// server-reported size, then its pre-formatted string.
  static String? _sizeLabelFor(DownloadTask task) {
    final bytes = task.fileSize ?? task.book.filesize;
    if (bytes != null) return formatFileSize(bytes);
    final s = task.book.filesizeString;
    return (s == null || s.isEmpty) ? null : s;
  }

  static String _extensionOf(String? declared, String location) {
    final d = (declared ?? '').trim().toLowerCase();
    if (d.isNotEmpty) return d;
    final dot = p.extension(location).replaceFirst('.', '').toLowerCase();
    return dot;
  }
}


/// Text for the plain-HTML pages, supplied by the app (localized) so
/// this service stays free of any BuildContext.
class WebPageStrings {
  final String homeTitle;
  final String downloadedSection;
  final String librarySection;
  final String download;
  final String read;
  final String notDownloaded;
  final String empty;
  final String backHome;
  final String notFound;
  final String convertFailed;

  /// The capsule text on a library book whose file is already on this
  /// phone ("已下载").
  final String downloadedTag;

  /// The "downloading" line on a card whose round is in flight
  /// ("正在下载…").
  final String downloading;

  /// The pack-all capsule ("全部打包").
  final String packAll;

  /// The web-triggered download link on a shelf book that is not on
  /// this phone ("下载到手机").
  final String downloadToPhone;

  /// The search results heading: `搜索"$q"`.
  final String Function(String q) searchHeading;

  /// The message page when there is nothing to pack.
  final String zipEmpty;

  /// Message pages after a web-triggered download: started / already
  /// on the phone / already downloading. Each auto-returns to the page
  /// the click came from.
  final String downloadStarted;
  final String alreadyDownloaded;
  final String alreadyDownloading;

  /// Plain-text body of the 401 answer: the visitor has no access
  /// token. Tells them to scan the QR code in the app; the token
  /// itself is never printed here.
  final String unauthorized;

  /// Link on the downloads heading row that reloads the page, so a
  /// reader sees a re-synced snapshot without finding the browser's
  /// own reload menu entry.
  final String refreshLink;

  const WebPageStrings({
    required this.homeTitle,
    required this.downloadedSection,
    required this.librarySection,
    required this.download,
    required this.read,
    required this.notDownloaded,
    required this.empty,
    required this.backHome,
    required this.notFound,
    required this.convertFailed,
    required this.downloadedTag,
    required this.downloading,
    required this.packAll,
    required this.downloadToPhone,
    required this.searchHeading,
    required this.zipEmpty,
    required this.downloadStarted,
    required this.alreadyDownloaded,
    required this.alreadyDownloading,
    required this.unauthorized,
    this.refreshLink = '',
  });

  static String _searchHeadingEn(String q) => 'Search "$q"';

  /// English defaults (used by tests and as a safe fallback).
  static const WebPageStrings english = WebPageStrings(
    homeTitle: 'zlibx books',
    downloadedSection: 'Downloaded books',
    librarySection: 'Library',
    download: 'Download',
    read: 'Read',
    notDownloaded: 'not downloaded',
    empty: 'Nothing here',
    backHome: 'Back to home',
    notFound: 'Not found',
    convertFailed: 'This text file could not be converted for reading.',
    downloadedTag: 'Downloaded',
    downloading: 'Downloading…',
    packAll: 'Pack all',
    downloadToPhone: 'Download to phone',
    searchHeading: _searchHeadingEn,
    zipEmpty: 'No downloaded books yet — the archive is empty.',
    downloadStarted: 'Download started — it counts against your daily '
        'quota. You can keep browsing; the lists update automatically '
        'and this page returns you where you were.',
    alreadyDownloaded: 'This book is already on the phone.',
    alreadyDownloading: 'A download for this book is already running — '
        'please wait.',
    unauthorized: 'This service needs an access token. On this phone, '
        'open zlibx, go to Settings → Web service, and scan the QR code.',
    refreshLink: 'Refresh',
  );
}

/// The app's resolved colors for its current theme, baked into the page
/// CSS (the `palette` passed to `WebService.start` / `WebService.refresh`)
/// so the web UI follows the app
/// — including Material You dynamic color, whose values only exist on
/// the app side. Colors are `#RRGGBB` strings, not `dart:ui` Colors:
/// they are interpolated straight into the stylesheet (the pages ship
/// no CSS variables — e-reader browsers are old by contract).
///
/// [dark] is the resolved brightness: it forces the page's scheme (no
/// `prefers-color-scheme` guessing) and drops card shadows.
class WebPalette {
  final String bg;
  final String card;
  final String text;
  final String muted;
  final String line;
  final String brand;
  final String brandStrong;
  final String brandSoft;
  final String brandSoftStrong;
  final String onBrand;
  final String onSoft;
  final String tile;
  final bool dark;

  const WebPalette({
    required this.bg,
    required this.card,
    required this.text,
    required this.muted,
    required this.line,
    required this.brand,
    required this.brandStrong,
    required this.brandSoft,
    required this.brandSoftStrong,
    required this.onBrand,
    required this.onSoft,
    required this.tile,
    required this.dark,
  });
}

// ───────────────────────── Response ─────────────────────────

/// One HTTP response, as decided by Dart and written to the socket
/// by the service's dispatcher.
///
/// One answered request: [status], [headers], and exactly one payload
/// — [body] for small in-memory answers (HTML, plain text, reader
/// assets), [bodyStream] for a generated stream (the zip), or
/// [filePath] for a real file on disk
/// that the dispatcher streams, bytes [fileStart]..[fileEnd] inclusive
/// (null start = 0, null end = end of file). [headers] always carries
/// Content-Type and Content-Length (and Content-Range for a 206), so
/// the dispatcher never has to guess a length. For a HEAD request the
/// descriptor is the same as for GET — the dispatcher, not the router,
/// drops the body.
///
/// A 416 carries `Content-Length: 0` (dart:io would otherwise send it
/// chunked, which bare-bones clients handle worse). Same status, same
/// Content-Range.
class WebResponse {
  final int status;
  final Map<String, String> headers;
  final Uint8List? body;
  final String? filePath;
  final int? fileStart;
  final int? fileEnd;

  /// A generated payload of known length (the zip): the dispatcher
  /// calls it once per GET and pipes the stream to the socket, so the
  /// whole thing never sits in memory. [headers] must carry the exact
  /// Content-Length.
  final Stream<List<int>> Function()? bodyStream;

  const WebResponse({
    required this.status,
    this.headers = const <String, String>{},
    this.body,
    this.filePath,
    this.fileStart,
    this.fileEnd,
    this.bodyStream,
  });

  /// Build a small in-memory HTML answer (UTF-8, `no-store`: the
  /// pages are dynamic — the snapshot swaps under them — so a browser
  /// must never answer a reload from its cache). [extraHeaders] are
  /// merged over the defaults (e.g. the reader page's security
  /// headers).
  static WebResponse html(
    int status,
    String body, {
    Map<String, String> extraHeaders = const <String, String>{},
  }) {
    final bytes = utf8.encode(body);
    return WebResponse(
      status: status,
      headers: <String, String>{
        'Content-Type': 'text/html; charset=utf-8',
        'Content-Length': bytes.length.toString(),
        'Cache-Control': 'no-store',
        ...extraHeaders,
      },
      body: Uint8List.fromList(bytes),
    );
  }

  /// A 302 to [location], with an empty body. [setCookie] adds one
  /// Set-Cookie header (the access-token cookie after a `?t=` visit).
  static WebResponse redirect(String location, {String? setCookie}) {
    return WebResponse(
      status: HttpStatus.found,
      headers: <String, String>{
        'Location': location,
        'Content-Length': '0',
        if (setCookie != null) 'Set-Cookie': setCookie,
      },
      body: Uint8List(0),
    );
  }

  /// Build a small plain-text answer.
  static WebResponse plain(int status, String body) {
    final bytes = utf8.encode(body);
    return WebResponse(
      status: status,
      headers: <String, String>{
        'Content-Type': 'text/plain; charset=utf-8',
        'Content-Length': bytes.length.toString(),
      },
      body: Uint8List.fromList(bytes),
    );
  }
}

typedef AssetLoader = Future<List<int>?> Function(String assetPath);
typedef PathResolver = Future<String?> Function(String location);


/// Thrown by `WebService.start` when the user denies the local-network
/// permission. The settings page catches it and shows a localized hint
/// (grant "Nearby devices" in system settings) instead of the generic
/// start-failed message.
class LocalNetworkPermissionDenied implements Exception {
  const LocalNetworkPermissionDenied();
}

/// Outcome of a web-triggered download request (/request-download).
enum WebDownloadRequest {
  /// A new download round was started.
  started,

  /// The book is already on this phone.
  alreadyDownloaded,

  /// A download for this book is already running or queued.
  alreadyDownloading,

  /// No such book in the snapshot.
  notFound,
}

/// The settings page's answer to a web-triggered download: enqueue
/// the book with the app's own download logic. Must NOT start a
/// second round for a book that is already downloading or downloaded
/// — the caller checks that first and reports it instead.
typedef RequestDownloadHandler =
    Future<WebDownloadRequest> Function(int bookId);
