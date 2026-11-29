// Renders the plain-HTML pages for the LAN web service (no
// JavaScript — e-readers must work). Pure apart from the strings and
// palette handed in: the snapshot is passed per render, so a swapped
// snapshot never needs a new renderer.
import '../reader_formats.dart';
import 'web_types.dart';
import '../web_reader_page.dart';

/// Renders the plain-HTML pages. Holds the current [WebPageStrings]
/// and [WebPalette]; the snapshot is passed to each render method, so
/// a swapped snapshot never needs a new renderer. Never touches the
/// socket and never calls `notifyListeners`.
class WebPageRenderer {
  WebPageStrings _strings;
  WebPalette? _palette;

  WebPageRenderer({
    WebPageStrings strings = WebPageStrings.english,
    WebPalette? palette,
  }) : _strings = strings,
       _palette = palette;

  /// The strings the pages are currently rendered with.
  WebPageStrings get strings => _strings;

  /// Swap the strings and/or palette (called by the service on start
  /// and refresh). Null arguments keep the current value.
  void update({WebPageStrings? strings, WebPalette? palette}) {
    if (strings != null) _strings = strings;
    if (palette != null) _palette = palette;
  }

  /// Set both unconditionally (called by the service on start, which
  /// always provides both: a null palette clears back to the default
  /// two-scheme CSS, matching the pre-split `_palette = palette`).
  void replace({required WebPageStrings strings, WebPalette? palette}) {
    _strings = strings;
    _palette = palette;
  }

  WebEntry entryFromFile(WebSnapshot snapshot, int index) {
    final f = snapshot.files[index];
    return WebEntry(
      bookId: f.bookId,
      title: f.title,
      author: f.author,
      extension: f.extension,
      coverUrl: f.coverUrl,
      fileIndex: index,
      sizeLabel: f.sizeLabel,
      description: f.description,
    );
  }

  // ── Plain-HTML pages (NO JavaScript — e-readers must work) ───────
  //
  // One shell for both layouts (see [detectWebLayout]): no sidebar.
  // The poem sits at the top-left of the main area, and each page
  // puts its own search box on its first heading row ([_headingRow])
  // — the "downloads" heading on the home page, the results heading
  // on the search page. The main area is a grid of borderless book
  // cards (cover left, title / author · format / actions right);
  // on mobile the grid degrades to a plain vertical stack of
  // horizontal card rows. The grid also degrades to a vertical stack
  // on readers that do not understand CSS grid.

  // Theme: by default the zlibx app's own look — forest green primary,
  // warm-paper background. When the screen hands over a [WebPalette]
  // (the app's resolved colorScheme, including Material You dynamic
  // color), ONE scheme is baked in — the app already decided the
  // brightness, so nothing is guessed from the browser.
  //
  // E-reader browsers are old: no CSS variables, no min()/clamp(),
  // no flex `gap` for the card internals, no JS. Colours are written
  // out per rule, and without a palette the dark scheme is the same
  // rule set emitted twice by [_darkRules] (once under the media
  // query, once under the forced `body.theme-dark`), so nothing
  // depends on newer CSS.
  static const String _font =
      '-apple-system,BlinkMacSystemFont,"Segoe UI","PingFang SC",'
      '"Hiragino Sans GB","Microsoft YaHei",Roboto,sans-serif';
  // easeOutCubic; app press feedback = scale 0.96 over 150ms.
  static const String _ease = 'cubic-bezier(0.215,0.61,0.355,1)';
  static const String _shadow = '0 6px 16px rgba(0,0,0,0.06)';

  /// The page CSS. Without a palette: two full schemes (light, and
  /// dark via `prefers-color-scheme` or the forced body class). With
  /// one: a single resolved scheme, still with zero CSS variables.
  static String _cssFor(WebPalette? p) {
    final bg = p?.bg ?? '#F8F7F5';
    final card = p?.card ?? '#FFFFFF';
    final text = p?.text ?? '#1A2421';
    final muted = p?.muted ?? '#5C6B64';
    final line = p?.line ?? '#E3E8E5';
    final brand = p?.brand ?? '#2D6A4F';
    final brandStrong = p?.brandStrong ?? '#245A42';
    final brandSoft = p?.brandSoft ?? '#E8F5EE';
    final brandSoftStrong = p?.brandSoftStrong ?? '#D3EBDD';
    final onBrand = p?.onBrand ?? '#FFFFFF';
    final onSoft = p?.onSoft ?? brand;
    final tile = p?.tile ?? '#EEF2EF';
    final dark = p?.dark ?? false;
    final shadow = dark ? 'none' : _shadow;
    final cardBorder = dark ? line : 'transparent';
    final colorScheme = dark ? 'dark' : 'light';
    final base =
        'body{margin:0;font-family:$_font;font-size:16px;line-height:1.5;'
        'color:$text;background:$bg;color-scheme:$colorScheme}'
        '.poem{color:$brand;letter-spacing:0.1em;margin:4px 0 24px}'
        '.head-row{display:flex;align-items:center;justify-content:space-between;'
        'gap:16px;flex-wrap:wrap;margin:8px 0 16px}'
        '.head-row h1,.head-row h2{margin:0;border-top:none;padding-top:0;'
        'flex:1 1 auto;min-width:0}'
        '.head-row .search{flex:0 1 320px;min-width:200px;margin:0}'
        '.search input{width:100%;box-sizing:border-box;border:1.5px solid transparent;'
        'border-radius:30px;padding:16px 24px;font-size:16px;line-height:1.5;'
        '-webkit-appearance:none;appearance:none;background:$card;color:$text;'
        'box-shadow:$shadow;transition:border-color 200ms $_ease}'
        '.search input:focus{outline:none;border-color:$brand}'
        '.pack-row{display:flex;align-items:center;justify-content:space-between;'
        'flex-wrap:wrap;gap:12px;margin-bottom:16px}'
        '.pack-row .zip-btn{margin:0}'
        '.main{padding:24px 20px 32px}'
        '.m-main{padding:24px 20px 32px}'
        'h1,h2{font-size:24px;font-weight:700;line-height:1.3;color:$text}'
        'h2{margin:32px 0 16px;padding-top:24px;border-top:1px solid $line}'
        // grid with a vertical-stack fallback: readers without CSS grid
        // see plain block-level cards, which already carry their own
        // bottom margin.
        '.grid{display:grid;grid-template-columns:repeat(auto-fill,minmax(300px,1fr));'
        'grid-column-gap:16px;column-gap:16px}'
        '.card{display:flex;align-items:flex-start;min-width:0;background:$card;'
        'border:1px solid $cardBorder;border-radius:20px;padding:16px;margin-bottom:16px;'
        'box-shadow:$shadow}'
        '.cover{width:90px;height:120px;flex:0 0 90px;margin-right:16px;'
        'object-fit:cover;border-radius:8px;background:$tile}'
        '.cover-ph{width:90px;height:120px;flex:0 0 90px;margin-right:16px;'
        'border-radius:8px;background:$brandSoft;color:$brand;'
        'display:flex;align-items:center;justify-content:center;font-size:32px;font-weight:700}'
        '.info{flex:1;min-width:0}'
        '.name{font-weight:700;color:$text;word-wrap:break-word}'
        '.meta{color:$muted;font-size:12px;margin-top:2px}'
        '.desc{color:$muted;font-size:12px;margin-top:4px;max-height:3em;'
        'display:-webkit-box;-webkit-line-clamp:2;-webkit-box-orient:vertical;overflow:hidden}'
        '.actions{margin-top:12px}'
        '.actions a{display:inline-block;border-radius:30px;padding:8px 20px;'
        'margin:0 8px 4px 0;font-size:14px;font-weight:600;line-height:1.4;'
        'text-decoration:none;color:$onBrand;background:$brand;'
        'transition:transform 150ms $_ease,background-color 150ms $_ease}'
        '.actions a+a{background:$brandSoft;color:$onSoft}'
        '.actions a:hover{background:$brandStrong}'
        '.actions a+a:hover{background:$brandSoftStrong}'
        '.dim{color:$muted}'
        '.zip-btn{display:inline-block;margin:0 0 16px;padding:16px 24px;border-radius:30px;'
        'font-size:16px;font-weight:600;text-decoration:none;color:$onBrand;background:$brand;'
        'transition:transform 150ms $_ease,background-color 150ms $_ease}'
        '.zip-btn:hover{background:$brandStrong}'
        '.actions a:active,.zip-btn:active{transform:scale(0.96)}'
        'a{color:$brand}'
        // Page margins follow the app: 20 on phones, 32 from 600, 48 from 1240.
        '@media (min-width:600px){.main{padding:24px 32px 32px}}'
        '@media (min-width:1240px){.main{padding:24px 48px 32px}}'
        // Mobile shell overrides (body.layout-mobile): the grid becomes
        // one stacked column of horizontal card rows with a smaller
        // cover and thumb-friendly buttons.
        'body.layout-mobile .grid{display:block}'
        'body.layout-mobile .cover,body.layout-mobile .cover-ph{width:64px;height:84px;flex-basis:64px}'
        'body.layout-mobile .cover-ph{font-size:26px}'
        'body.layout-mobile .actions a{padding:12px 20px;font-size:16px}';
    if (p != null) return base;
    return '$base'
        '@media (prefers-color-scheme:dark){${_darkRules('body:not(.theme-light)')}}'
        '${_darkRules('body.theme-dark')}';
  }

  /// The dark scheme (app dark palette), scoped under [b] — the body
  /// selector that switches it on.
  static String _darkRules(String b) =>
      '$b{color:#E6ECE7;background:#121712;color-scheme:dark}'
      '$b .poem{color:#52B788}'
      '$b h1,$b h2,$b .name{color:#E6ECE7}'
      '$b h2{border-top-color:#2A2F2A}'
      '$b .search input{background:#252D26;color:#E6ECE7;box-shadow:none}'
      '$b .search input:focus{border-color:#52B788}'
      '$b .card{background:#1B221C;border-color:#2A2F2A;box-shadow:none}'
      '$b .cover{background:#252D26}'
      '$b .cover-ph{background:#1F3F2F;color:#52B788}'
      '$b .meta,$b .desc,$b .dim{color:#B2BDB4}'
      '$b a{color:#52B788}'
      '$b .actions a,$b .zip-btn{background:#52B788;color:#0F2418}'
      '$b .actions a+a{background:#1F3F2F;color:#52B788}'
      '$b .actions a:hover,$b .zip-btn:hover{background:#6BC79B}'
      '$b .actions a+a:hover{background:#2A5340}';

  static final String _css = _cssFor(null);

  /// Every page carries its layout on the `<body>` so tests (and CSS)
  /// can tell the shells apart: `layout-pc` or `layout-mobile`, plus
  /// `theme-light` / `theme-dark` when `?theme=` forces a scheme.
  /// Message pages ([messagePage]) keep the PC shell.
  String _page(
    String title,
    String body, {
    WebLayout layout = WebLayout.pc,
    WebTheme theme = WebTheme.auto,
    String headExtra = '',
  }) {
    final palette = _palette;
    // With the app palette handed over, the scheme is already resolved:
    // forcing the body class keeps shadows / color-scheme on the right
    // side instead of guessing from prefers-color-scheme.
    final effectiveTheme = palette != null
        ? (palette.dark ? WebTheme.dark : WebTheme.light)
        : theme;
    final layoutCls = layout == WebLayout.mobile
        ? 'layout-mobile'
        : 'layout-pc';
    final cls = effectiveTheme == WebTheme.light
        ? '$layoutCls theme-light'
        : effectiveTheme == WebTheme.dark
        ? '$layoutCls theme-dark'
        : layoutCls;
    final css = palette == null ? _css : _cssFor(palette);
    return '<!DOCTYPE html><html><head><meta charset="utf-8">'
        '<meta name="viewport" content="width=device-width, initial-scale=1">'
        '<link rel="icon" type="image/png" href="/icon.png">'
        '<link rel="apple-touch-icon" href="/icon.png">'
        '<title>${escapeHtml(title)}</title><style>$css</style>$headExtra</head>'
        '<body class="$cls">$body</body></html>';
  }

  /// Every page shares this shell: no sidebar — the poem sits at the
  /// top-left of the main area, and the page's own content follows.
  String _layout(String main) =>
      '<main class="main"><div class="poem">邂逅相遇，适我愿兮</div>$main</main>';

  /// The mobile shell: the same arrangement as PC — poem on top,
  /// content below. No sidebar, nothing hover-dependent.
  String _mobileLayout(String main) =>
      '<main class="m-main"><div class="poem">邂逅相遇，适我愿兮</div>$main</main>';

  /// A section heading with the search box on the same row, right
  /// end: the heading takes the free space, the form keeps a fixed-ish
  /// width, and the row wraps on narrow screens so the box is never
  /// squeezed away.
  String _headingRow(String heading, {String searchValue = ''}) {
    final value = searchValue.isEmpty
        ? ''
        : ' value="${escapeHtml(searchValue)}"';
    return '<div class="head-row">$heading'
        '<form class="search" method="get" action="/search">'
        '<input name="q" type="search"$value>'
        '</form></div>';
  }

  String messagePage(String message, {String headExtra = ''}) => _page(
    message,
    _layout(
      '<p>${escapeHtml(message)}</p>'
      '<p><a href="/">${escapeHtml(_strings.backHome)}</a></p>',
    ),
    headExtra: headExtra,
  );

  /// First character of [title], for the no-cover tile ('?' when empty).
  static String _firstChar(String title) =>
      title.isEmpty ? '?' : String.fromCharCode(title.runes.first);

  /// One book card, after Legado's bookshelf: borderless, cover on
  /// the left, title / author · format · size / description / actions
  /// on the right. A downloaded book gets [Download] and, when it
  /// can be opened, [Read] —
  /// foliate formats go to /read, a PDF goes straight to /book so
  /// the browser's own PDF viewer opens it. A book that is not on
  /// this phone gets a "download to phone" trigger link, unless a
  /// download for it is already running — then it just says
  /// "downloading". (Legado shows chapter counts and read progress
  /// here; zlibx has no such data, so its lines are title,
  /// author · format · size, description, actions.)
  String bookCard(WebEntry e, {bool library = false}) {
    final b = StringBuffer('<article class="card">');
    final cover = e.coverUrl;
    if (cover != null && cover.isNotEmpty) {
      // A remote (Z-Library / Anna's Archive) URL can be dead or
      // hotlink-protected — the browser then shows a broken image with
      // the alt text, and the card loses its cover box. Swap it, in
      // place, for the same first-letter tile a no-cover book gets: one
      // cover box size for every card, nothing stays broken. Inline
      // attribute handler, not a <script> tag — the page still ships no
      // script tag.
      b.write(
        '<img class="cover" src="${escapeHtml(cover)}" loading="lazy" '
        'alt="${escapeHtml(e.title)}" '
        'data-ph="${escapeHtml(_firstChar(e.title))}" '
        "onerror=\"var p=document.createElement('div');"
        "p.className='cover-ph';p.setAttribute('aria-hidden','true');"
        "p.textContent=this.dataset.ph||'?';this.replaceWith(p)\">",
      );
    } else {
      b.write(
        '<div class="cover-ph" aria-hidden="true">'
        '${escapeHtml(_firstChar(e.title))}</div>',
      );
    }
    b.write('<div class="info">');
    final title = escapeHtml(e.title);
    b.write('<div class="name">$title</div>');
    final meta = [
      if (e.author.isNotEmpty) e.author,
      if (e.extension.isNotEmpty) e.extension.toUpperCase(),
      if (e.sizeLabel != null && e.sizeLabel!.isNotEmpty) e.sizeLabel!,
    ].join(' • ');
    if (meta.isNotEmpty) {
      b.write('<div class="meta">${escapeHtml(meta)}</div>');
    }
    final desc = e.description;
    if (desc != null) {
      final clean = stripHtml(desc).trim();
      if (clean.isNotEmpty) {
        b.write(
          '<div class="desc">${escapeHtml(truncateDescription(clean))}</div>',
        );
      }
    }
    final index = e.fileIndex;
    if (index != null) {
      b.write('<div class="actions">');
      b.write(
        '<a href="/download/$index">'
        '${escapeHtml(library ? _strings.downloadedTag : _strings.download)}</a>',
      );
      final ext = e.extension.toLowerCase();
      if (isReadableExtension(ext)) {
        b.write(' <a href="/read/$index">${escapeHtml(_strings.read)}</a>');
      } else if (isPdfExtension(ext)) {
        b.write(' <a href="/book/$index">${escapeHtml(_strings.read)}</a>');
      }
      b.write('</div>');
    } else if (e.downloadPending) {
      b.write(
        '<div class="actions">'
        '<span class="dim">${escapeHtml(_strings.downloading)}</span>'
        '</div>',
      );
    } else if (e.bookId != null) {
      b.write(
        '<div class="actions">'
        '<a href="/request-download/${e.bookId}">'
        '${escapeHtml(_strings.downloadToPhone)}</a>'
        '</div>',
      );
    } else {
      b.write(
        '<div class="actions"><span class="dim">'
        '${escapeHtml(_strings.notDownloaded)}</span></div>',
      );
    }
    b.write('</div></article>');
    return b.toString();
  }

  String _grid(Iterable<String> cards) => cards.isEmpty
      ? '<p class="dim">${escapeHtml(_strings.empty)}</p>'
      : '<div class="grid">${cards.join()}</div>';

  String homePage(WebSnapshot snapshot, WebLayout layout, [WebTheme theme = WebTheme.auto]) {
    // 有下载在途时首页每 8 秒自刷新——完成的那一次刷新正好把新书
    // 带进列表，任务清空后 meta 消失、刷新自动停止。阅读页（/read）
    // 永不自动刷新。
    final headExtra = snapshot.pendingBookIds.isEmpty
        ? ""
        : '<meta http-equiv="refresh" content="8; url=/">';
    final downloaded = [
      for (var i = 0; i < snapshot.files.length; i++) bookCard(entryFromFile(snapshot, i)),
    ];
    final library = snapshot.library.map((e) => bookCard(e, library: true));
    // The pack-all and reload capsules share one row, symmetric: pack
    // all on the left, reload on the right. An empty href navigates to
    // the current URL: a plain reload that picks up the phone's latest
    // snapshot without breaking anything.
    final packAll = downloaded.isEmpty
        ? ''
        : '<a class="zip-btn" href="/zip/all">'
              '${escapeHtml(_strings.packAll)}</a>';
    final reload = _strings.refreshLink.isEmpty
        ? ''
        : '<a class="zip-btn" href="">${escapeHtml(_strings.refreshLink)}</a>';
    final packRow = packAll.isEmpty && reload.isEmpty
        ? ''
        : '<div class="pack-row">$packAll$reload</div>';
    final main =
        '${_headingRow(
          '<h2 id="downloaded">${escapeHtml(_strings.downloadedSection)} (${downloaded.length})</h2>',
        )}'
        '$packRow'
        '${_grid(downloaded)}'
        '<h2 id="library">${escapeHtml(_strings.librarySection)} (${library.length})</h2>'
        '${_grid(library)}';
    return _page(
      _strings.homeTitle,
      layout == WebLayout.mobile ? _mobileLayout(main) : _layout(main),
      layout: layout,
      theme: theme,
      headExtra: headExtra,
    );
  }

  /// Search results, in the same shell: the search term at the top,
  /// a link back home, and the matching cards (or the empty state).
  /// The search box stays on the results heading row, so the term
  /// can be changed without going back home.
  String searchPage(
    String q,
    List<String> cards,
    WebLayout layout, [
    WebTheme theme = WebTheme.auto,
  ]) {
    final heading = escapeHtml(_strings.searchHeading(q));
    final main =
        '<p><a href="/">${escapeHtml(_strings.backHome)}</a></p>'
        '${_headingRow('<h1>$heading</h1>', searchValue: q)}'
        '${_grid(cards)}';
    return _page(
      _strings.searchHeading(q),
      layout == WebLayout.mobile ? _mobileLayout(main) : _layout(main),
      layout: layout,
      theme: theme,
    );
  }

}
