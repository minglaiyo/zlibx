// The LAN web service: lets other devices on the same hotspot / Wi-Fi
//   * download the books on this phone from a plain-HTML home page
//     (no JavaScript, so e-readers and weak browsers work), and
//   * read shelf books in the user's own desktop browser through the
//     vendored foliate-js reader (/read, /book, /reader-assets).
//
// The HTTP transport is a plain Dart [HttpServer]: one 0.0.0.0 socket on
// the fixed port 8080. An earlier native Kotlin rewrite (LanWebServer)
// was reverted — it was built on a misdiagnosis. The server had
// stopped accepting connections from other devices, and the socket
// was blamed, but the real cause was Android 17's local-network
// protection: targetSdk 37 apps need the ACCESS_LOCAL_NETWORK runtime
// permission, without it inbound TCP from other devices times out in
// the network stack before the SYN reaches any socket (Legado targets
// a lower SDK and is exempt). So [start] asks the native side
// (MethodChannel "zlibx/local_network") to ensure the permission is
// granted before binding. Dart answers each request through
// [handleRequest], which returns a [WebResponse] descriptor; [_dispatch]
// writes the status line, headers and body to the HttpResponse
// (streaming files from disk with Range support).
//
// Lifecycle rules (each one cost a delivery before):
//  * [WebService.shared] is a process singleton. The settings page may
//    be left and re-entered freely; ONLY [stop] (the Stop button) stops
//    the server. Never call stop from a widget's dispose().
//  * Port 8080 is fixed; only when it cannot be bound does the server
//    fall back to a system-chosen port, and [port] is always the one
//    actually in use.
//  * The book lists are a snapshot taken at start; they do not follow
//    later downloads / favourites. Restarting refreshes them.
//  * Files are addressed ONLY by their index in the snapshot — a
//    request path never names a file system path.
//  * Every response is answered with `Connection: close`: one request
//    per connection, no keep-alive.
//  * Large files are never held in memory: downloads and /book stream
//    from disk (Range / If-Range / ETag so a browser can resume), the
//    zip is generated on the fly (`StreamingZip`), and TXT -> EPUB
//    conversion runs in a background isolate and is served from its
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../utils/diagnostics.dart';
import 'media_store.dart';
import 'saf_folder_access.dart';
import 'txt_to_epub.dart';
import 'web/web_pages.dart';
import 'web/web_routes.dart';
import 'web/web_types.dart';

export 'web/web_types.dart';

Future<List<int>?> _bundleAsset(String assetPath) async {
  try {
    final data = await rootBundle.load(assetPath);
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  } catch (_) {
    return null;
  }
}

class WebService extends ChangeNotifier {
  /// The one instance shared by the settings page and the server.
  static final WebService shared = WebService();

  /// The only native call the service needs: the Android 17
  /// local-network permission (MethodChannel "zlibx/local_network",
  /// `ensureLocalNetworkPermission`). Everything else is Dart.
  static const MethodChannel _permissionChannel =
      MethodChannel('zlibx/local_network');

  final AssetLoader _loadAsset;
  final PathResolver _resolvePath;
  final TxtToEpub _txt;

  /// Renders the plain-HTML pages. Holds the current strings and
  /// palette; updated on [start] / [refresh].
  late final WebPageRenderer _renderer;

  /// Answers HTTP requests. Owns the resolved-path cache.
  late final WebRoutes _routes;

  WebService({
    AssetLoader? assetLoader,
    PathResolver? pathResolver,
    TxtToEpub? txtConverter,
  }) : _loadAsset = assetLoader ?? _bundleAsset,
       _resolvePath = pathResolver ?? _defaultResolvePath,
       _txt = txtConverter ?? TxtToEpub() {
    _renderer = WebPageRenderer();
    _routes = WebRoutes(
      loadAsset: _loadAsset,
      resolvePath: _resolvePath,
      txt: _txt,
      renderer: _renderer,
    );
  }

  /// Default path resolution: content:// URIs resolve through
  /// MediaStore to a real path; plain paths go through the SAF folder
  /// grant, so an orphaned file (stat-able but not openable) is
  /// materialized into the cache first. A file that opens directly
  /// passes through unchanged.
  static Future<String?> _defaultResolvePath(String location) async {
    if (MediaStoreFiles.isContentUri(location)) {
      return MediaStoreFiles.realPath(location);
    }
    return SafFolderAccess().readablePath(location);
  }

  HttpServer? _server;
  WebSnapshot _snapshot = const WebSnapshot();
  WebPageStrings _strings = WebPageStrings.english;
  WebPalette? _palette;

  /// Set by [start]: the screen's download trigger (item 3). Null
  /// when the caller did not provide it — that route then degrades.
  RequestDownloadHandler? _onRequestDownload;

  /// The one-time access token for this run: fresh on every [start],
  /// dead on [stop]. Shown in the settings page's URL and QR code;
  /// the gate in [WebRoutes] checks it against the `zlibx_t` cookie
  /// or the `t` query parameter. Never written to any log.
  String? _accessToken;

  /// The current access token, or null while stopped.
  String? get accessToken => _accessToken;

  /// Replace the running token with a fresh one. The settings page
  /// offers this as "regenerate token": old QR codes and cookies
  /// stop working at once. No-op while stopped.
  void regenerateToken() {
    if (_server == null) return;
    _accessToken = _newToken();
    notifyListeners();
  }

  /// One fresh token: 16 random bytes, base64url (no padding, so it
  /// is safe in a URL query and a cookie value alike).
  static String _newToken() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    return base64UrlEncode(bytes);
  }

  bool get isRunning => _server != null;

  /// The port actually bound, or null when stopped.
  int? get port => _server?.port;

  WebSnapshot get snapshot => _snapshot;

  /// Start serving [snapshot]. Idempotent: starting while running just
  /// returns the current port (the snapshot is NOT replaced — stop and
  /// start again to refresh it).
  ///
  /// Binds one 0.0.0.0 socket on [preferredPort]; when that port is
  /// taken, a system-chosen port is used instead, and [port] is always
  /// the one actually in use. [onRequestDownload] is the screen's
  /// callback for the web-triggered download.
  Future<int> start({
    required WebSnapshot snapshot,
    WebPageStrings strings = WebPageStrings.english,
    WebPalette? palette,
    int preferredPort = kWebServicePort,
    RequestDownloadHandler? onRequestDownload,
  }) async {
    final running = _server;
    if (running != null) return running.port;

    // Android 17+ (targetSdk 37) blocks local-network sockets without
    // the ACCESS_LOCAL_NETWORK runtime permission: without it, inbound
    // TCP from other devices times out in the network stack, before
    // the SYN ever reaches our socket. Ask the native side to make
    // sure it is granted before binding.
    if (!await _ensureLocalNetworkPermission()) {
      throw const LocalNetworkPermissionDenied();
    }

    _snapshot = snapshot;
    _routes.clearPathCache();
    _strings = strings;
    _palette = palette;
    _renderer.replace(strings: strings, palette: palette);
    _onRequestDownload = onRequestDownload;
    // A fresh token for every run: a token from an earlier run never
    // works again, and stopping the server kills the current one.
    _accessToken = _newToken();
    HttpServer server;
    try {
      server = await HttpServer.bind(
        InternetAddress.anyIPv4,
        preferredPort,
      );
    } on SocketException {
      // Preferred port taken by another program: any free port.
      server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
    }
    _server = server;
    server.listen(
      _dispatch,
      onError: (Object e) => logIgnored('web_service', e),
    );
    notifyListeners();
    return server.port;
  }

  /// Swap the served snapshot — and optionally the page strings and the
  /// download callback — WHILE RUNNING. Every new request reads the
  /// snapshot fresh, and streaming responses hold their own file
  /// handles, so nothing breaks: a browser only needs to reload the
  /// page to see the new state. No rebind, no lost connections.
  ///
  /// No-op while stopped (the next [start] picks the data up).
  /// [strings] / [onRequestDownload] are kept when omitted.
  void refresh({
    required WebSnapshot snapshot,
    WebPageStrings? strings,
    WebPalette? palette,
    RequestDownloadHandler? onRequestDownload,
  }) {
    if (_server == null) return;
    _snapshot = snapshot;
    // Resolved paths belong to the old snapshot's locations.
    _routes.clearPathCache();
    if (strings != null) _strings = strings;
    if (palette != null) _palette = palette;
    if (onRequestDownload != null) _onRequestDownload = onRequestDownload;
    _renderer.update(strings: _strings, palette: _palette);
    notifyListeners();
  }

  // ── Live snapshot source (background sync) ────────────────────────
  //
  // The download engine calls [markDownloadChanged] on meaningful
  // changes (task status transitions, removals, shelf changes); the
  // service rebuilds the snapshot through the registered builder and
  // swaps it in — no web service screen needs to be mounted for the
  // browser to catch up (a phone locked mid-reading still pushes).

  /// Registered by the web service screen at [start]: rebuilds the
  /// snapshot from live provider state (the download notifier reads
  /// its own tasks and the shelf provider — no widget refs involved).
  Future<WebSnapshot> Function()? _liveSnapshotBuilder;

  /// Rebuilt per swap so a web-triggered download always sees the
  /// current shelf.
  RequestDownloadHandler? _liveRequestDownload;
  Timer? _liveDebounce;

  /// Signature of the snapshot already swapped in, so progress-tick
  /// rebuilds with unchanged content do not churn the snapshot (and
  /// the resolved-path cache) for nothing.
  String _liveSignature = '';

  /// Register the live snapshot source. [onRequestDownload] is stored
  /// and re-wrapped per swap around the freshly built snapshot.
  void setLiveSource({
    required Future<WebSnapshot> Function() buildSnapshot,
    required RequestDownloadHandler onRequestDownload,
  }) {
    _liveSnapshotBuilder = buildSnapshot;
    _liveRequestDownload = onRequestDownload;
  }

  /// A meaningful download/shelf change happened. Coalesces bursts
  /// (a download round flips several tasks in quick succession) into
  /// one rebuild. No-op while stopped or without a live source.
  void markDownloadChanged() {
    if (_server == null || _liveSnapshotBuilder == null) return;
    _liveDebounce?.cancel();
    _liveDebounce = Timer(const Duration(milliseconds: 800), () {
      unawaited(_refreshFromLiveSource());
    });
  }

  Future<void> _refreshFromLiveSource() async {
    final builder = _liveSnapshotBuilder;
    if (_server == null || builder == null) return;
    final snapshot = await builder();
    if (_server == null) return;
    final signature = [
      for (final f in snapshot.files) '${f.bookId}:${f.coverUrl ?? ''}',
      for (final e in snapshot.library)
        '${e.bookId}:${e.fileIndex ?? -1}:${e.downloadPending ? 1 : 0}',
    ].join('|');
    if (signature == _liveSignature) return;
    _liveSignature = signature;
    refresh(snapshot: snapshot, onRequestDownload: _liveRequestDownload);
  }

  /// Ask the native side to ensure the local-network permission is
  /// granted (Android 17+ only; older Android answers true at once).
  /// Returns false when the user denied it. A missing channel method
  /// (unit tests, older builds) counts as granted — there is no such
  /// gate on those platforms.
  Future<bool> _ensureLocalNetworkPermission() async {
    try {
      return await _permissionChannel.invokeMethod<bool>(
            'ensureLocalNetworkPermission',
          ) ??
          true;
    } on MissingPluginException {
      return true;
    }
  }

  /// Stop serving. Called ONLY from the Stop button.
  Future<void> stop() async {
    final server = _server;
    if (server == null) return;
    _server = null;
    _accessToken = null;
    _liveDebounce?.cancel();
    _routes.clearPathCache();
    await server.close(force: true);
    notifyListeners();
  }

  /// One incoming connection: route it through [handleRequest] and
  /// write the descriptor to the response. [request.uri.path] is
  /// already percent-decoded by dart:io and has no query string;
  /// header names are lowered here so `range` is always found.
  /// [request.uri.queryParameters] is passed through for /search.
  Future<void> _dispatch(HttpRequest request) async {
    try {
      final headers = <String, String>{};
      request.headers.forEach((name, values) {
        headers[name.toLowerCase()] = values.join(', ');
      });
      final response = await handleRequest(
        method: request.method,
        path: request.uri.path,
        query: request.uri.queryParameters,
        headers: headers,
        remoteAddress: request.connectionInfo?.remoteAddress,
      );
      final httpResponse = request.response;
      httpResponse.statusCode = response.status;
      response.headers.forEach((name, value) {
        httpResponse.headers.set(name, value);
      });
      // One request per connection, as documented above.
      httpResponse.persistentConnection = false;
      final isHead = request.method.toUpperCase() == 'HEAD';
      if (!isHead) {
        final filePath = response.filePath;
        if (filePath != null) {
          final file = File(filePath);
          final start = response.fileStart ?? 0;
          final end = response.fileEnd;
          await httpResponse.addStream(
            file.openRead(start, end == null ? null : end + 1),
          );
        } else if (response.bodyStream != null) {
          await httpResponse.addStream(response.bodyStream!());
        } else if (response.body != null) {
          httpResponse.add(response.body!);
        }
      }
      await httpResponse.close();
    } catch (error) {
      logIgnored('web_service', error);
      try {
        final httpResponse = request.response;
        httpResponse.statusCode = HttpStatus.internalServerError;
        httpResponse.persistentConnection = false;
        httpResponse.headers.set(
          HttpHeaders.contentTypeHeader,
          'text/plain; charset=utf-8',
        );
        httpResponse.write('Internal Server Error');
        await httpResponse.close();
      } catch (e) {
        // Response already started / closed: nothing more to do.
        logIgnored('web_service', e);
      }
    }
  }

  /// Answer one HTTP request, as a [WebResponse] for [_dispatch] to
  /// write. Pure apart from file reads and TXT conversion, so it
  /// is unit-testable without any socket. [path] is the percent-
  /// decoded request path (query string already stripped);
  /// [query] is the decoded query string, used by /search;
  /// [headers] may use any casing (only `range` is read); keys are
  /// normalised to lowercase on entry. [remoteAddress] is the peer
  /// the socket saw (null fails the gate closed).
  ///
  /// Delegates to [WebRoutes.handleRequest] with the current snapshot,
  /// the download callback, the peer address and the current token.
  Future<WebResponse> handleRequest({
    required String method,
    required String path,
    Map<String, String> query = const <String, String>{},
    Map<String, String> headers = const <String, String>{},
    InternetAddress? remoteAddress,
  }) =>
      _routes.handleRequest(
        method: method,
        path: path,
        query: query,
        headers: headers,
        snapshot: _snapshot,
        onRequestDownload: _onRequestDownload,
        remoteAddress: remoteAddress,
        accessToken: _accessToken,
      );
}
