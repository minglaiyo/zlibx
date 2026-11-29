/// The reader page's CSS and body HTML (see web_reader_page.dart).
///
/// Neither string contains `$` or backslashes, so no Dart escaping is
/// involved. [readerBodyHtml] takes the already-escaped title - the
/// assembler owns escaping, so this file never imports
/// web_reader_page.dart.

/// The `<style>...</style>` block of the reader page.
const String readerCss = '''<style>
  :root { --bg:#fbfaf7; --fg:#1d1d1f; --bar:#efece4; --line:#d8d3c6; --accent:#2f6f4f; }
  :root[data-theme="dark"] { --bg:#16181a; --fg:#d9d9d6; --bar:#202326; --line:#33373b; --accent:#7fc29b; }
  * { box-sizing: border-box; }
  html, body { height: 100%; margin: 0; background: var(--bg); color: var(--fg);
    font-family: system-ui, -apple-system, "Segoe UI", "PingFang SC", "Microsoft YaHei", sans-serif; }
  #app { display: flex; flex-direction: column; height: 100%; }
  #bar { display: flex; align-items: center; gap: 8px; padding: 6px 10px;
    background: var(--bar); border-bottom: 1px solid var(--line); }
  #bar .title { flex: 1; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; font-size: 14px; }
  button { background: transparent; color: var(--fg); border: 1px solid var(--line);
    border-radius: 6px; padding: 4px 10px; font-size: 14px; cursor: pointer; }
  button:hover { border-color: var(--accent); }
  #main { flex: 1; display: flex; min-height: 0; }
  #toc, #notes { width: 280px; max-width: 280px; overflow: auto; padding: 8px 0;
    background: var(--bar); border-right: 1px solid var(--line);
    transition: opacity .2s, max-width .2s, padding .2s, border-width .2s; }
  #toc[hidden], #notes[hidden] { display: none; }
  body.idle #toc, body.idle #notes { opacity: 0; max-width: 0; padding: 0;
    border-width: 0; pointer-events: none; overflow: hidden; }
  #toc a { display: block; padding: 6px 14px; color: var(--fg); text-decoration: none;
    font-size: 13px; line-height: 1.4; }
  #toc a:hover { background: var(--line); }
  #toc a.sub { padding-left: 28px; }
  .note-item { position: relative; padding: 8px 34px 8px 14px; font-size: 13px;
    line-height: 1.5; border-bottom: 1px solid var(--line); cursor: pointer; }
  .note-item:hover { background: var(--line); }
  .note-item .excerpt { display: block; font-size: 12px; opacity: .75; }
  .note-item .note-text { display: block; margin-top: 3px; white-space: pre-wrap; }
  .note-item .note-del { position: absolute; right: 8px; top: 8px; padding: 0 6px;
    font-size: 15px; line-height: 1.3; }
  .notes-empty { padding: 14px; font-size: 12px; opacity: .7; line-height: 1.6; }
  #note-pop { position: fixed; z-index: 25; width: min(320px, 80vw); padding: 12px 14px;
    background: var(--bar); color: var(--fg); border: 1px solid var(--line);
    border-radius: 8px; box-shadow: 0 8px 26px rgba(0,0,0,.22); font-size: 13px;
    line-height: 1.6; white-space: pre-wrap; }
  #note-pop[hidden] { display: none; }
  #note-pop button { position: absolute; right: 4px; top: 4px; padding: 0 7px; font-size: 16px; }
  #sel-note { position: fixed; z-index: 26; padding: 4px 10px; font-size: 12px;
    background: var(--accent); color: #fff; border: 0; border-radius: 14px;
    box-shadow: 0 4px 14px rgba(0,0,0,.25); }
  #sel-note[hidden] { display: none; }
  #stage { flex: 1; min-width: 0; position: relative; }
  #status { position: absolute; inset: 0; display: flex; align-items: center;
    justify-content: center; padding: 24px; text-align: center; line-height: 1.6; }
  #status[hidden] { display: none; }
  foliate-view { display: block; width: 100%; height: 100%; }
  #bar, #foot { max-height: 80px; overflow: hidden;
    transition: opacity .2s, max-height .2s, padding .2s, border-width .2s; }
  #foot { display: flex; align-items: center; gap: 12px;
    padding: 4px 12px; font-size: 12px; background: var(--bar); border-top: 1px solid var(--line); }
  /* Fullscreen stays clean while reading: the bars collapse completely
     instead of leaving empty strips, and paging never brings them back. */
  body.idle #bar, body.idle #foot { opacity: 0; pointer-events: none;
    max-height: 0; padding-top: 0; padding-bottom: 0; border-width: 0; }
  #progress { position: relative; flex: 1; height: 18px; border-radius: 9px; cursor: pointer;
    display: flex; align-items: center; justify-content: flex-end; padding: 0 8px; overflow: hidden; }
  #progress:hover { background: var(--line); }
  #progress-fill { position: absolute; inset: 0 auto 0 0; width: 0%;
    background: var(--accent); opacity: .22; pointer-events: none; }
  #where { position: relative; font-variant-numeric: tabular-nums; }
  /* ── Shortcut settings ── */
  .modal { position: fixed; inset: 0; z-index: 20; display: flex; align-items: center;
    justify-content: center; padding: 16px; background: rgba(0,0,0,.45); }
  .modal[hidden] { display: none; }
  .sheet { width: min(560px, 100%); max-height: 86vh; overflow: auto; padding: 16px 18px;
    background: var(--bar); color: var(--fg); border: 1px solid var(--line);
    border-radius: 10px; box-shadow: 0 12px 40px rgba(0,0,0,.25); }
  .sheet-head { display: flex; align-items: center; justify-content: space-between; }
  .sheet-head button { padding: 0 8px; font-size: 20px; line-height: 1.3; }
  .hint { margin: 6px 0 12px; font-size: 12px; opacity: .72; line-height: 1.5; }
  .key-row { display: flex; align-items: center; justify-content: space-between; gap: 12px;
    padding: 7px 0; border-top: 1px solid var(--line); font-size: 13px; }
  .key-chips { display: flex; flex-wrap: wrap; gap: 6px; justify-content: flex-end; }
  .key-chip, .key-add { padding: 3px 9px; font-size: 12px; min-width: 34px; }
  .key-chip.recording, .key-add.recording { border-color: var(--accent); color: var(--accent); }
  .key-chip.static { cursor: default; }
  .style-row { display: flex; align-items: center; justify-content: space-between; gap: 12px;
    padding: 9px 0; border-top: 1px solid var(--line); font-size: 13px; }
  .style-row input[type=range] { width: 190px; accent-color: var(--accent); }
  .style-row select { background: var(--bg); color: var(--fg); border: 1px solid var(--line);
    border-radius: 6px; padding: 4px 8px; font-size: 13px; }
  .scope { display: flex; align-items: center; gap: 6px; margin-top: 8px; font-size: 12px; }
  .scope select { background: var(--bg); color: var(--fg); border: 1px solid var(--line);
    border-radius: 6px; padding: 3px 6px; font-size: 12px; }
  .sheet-foot { display: flex; justify-content: flex-end; gap: 8px; margin-top: 14px; }
  #note-input { width: 100%; min-height: 90px; resize: vertical; padding: 8px;
    background: var(--bg); color: var(--fg); border: 1px solid var(--line);
    border-radius: 6px; font: inherit; font-size: 13px; }
  #toast { position: fixed; z-index: 30; left: 50%; bottom: 46px; transform: translateX(-50%);
    max-width: 80vw; padding: 8px 14px; border-radius: 8px; font-size: 13px;
    background: var(--bar); color: var(--fg); border: 1px solid var(--line);
    box-shadow: 0 6px 20px rgba(0,0,0,.2); }
  #toast[hidden] { display: none; }
</style>''';

/// The `<body>` skeleton with the four modals (keys / help / style /
/// note), the note popup and the toast.
///
/// [escapedTitle] is the book title after [escapeHtml] (applied by the
/// assembler); it is interpolated into the top bar only.
String readerBodyHtml(String escapedTitle) => '''<body>
<div id="app">
  <div id="bar">
    <button id="btn-keys" title="Shortcuts">⌨</button>
    <button id="btn-style" title="Typography">Aa</button>
    <button id="btn-toc" title="Contents">☰</button>
    <button id="btn-notes" title="Annotations">✎</button>
    <div class="title">$escapedTitle</div>
    <button id="btn-font-" title="A−">A−</button>
    <button id="btn-font+" title="A+">A+</button>
    <button id="btn-theme" title="Theme">◐</button>
    <button id="btn-fullscreen" title="Fullscreen">⛶</button>
    <button id="btn-prev" title="←">‹</button>
    <button id="btn-next" title="→">›</button>
  </div>
  <div id="main">
    <nav id="toc" hidden></nav>
    <nav id="notes" hidden></nav>
    <div id="stage">
      <div id="status">…</div>
    </div>
  </div>
  <div id="foot">
    <div id="progress" role="slider" tabindex="0" aria-valuemin="0" aria-valuemax="100" aria-valuenow="0">
      <div id="progress-fill"></div><span id="where">0%</span>
    </div>
    <a href="/" style="color:var(--accent)">⌂</a>
  </div>
</div>
<div id="keys-modal" class="modal" hidden>
  <div class="sheet" role="dialog" aria-modal="true">
    <div class="sheet-head"><strong id="keys-title"></strong><button id="keys-close" title="Close">×</button></div>
    <p class="hint" id="keys-hint"></p>
    <label class="scope"><span id="keys-scope-label"></span>
      <select id="keys-scope"><option value="book"></option><option value="global"></option></select></label>
    <div id="keys-list"></div>
    <div class="sheet-foot">
      <button id="keys-reset"></button><button id="keys-done"></button>
    </div>
  </div>
</div>
<div id="help-modal" class="modal" hidden>
  <div class="sheet" role="dialog" aria-modal="true">
    <div class="sheet-head"><strong id="help-title"></strong><button id="help-close" title="Close">×</button></div>
    <p class="hint" id="help-hint"></p>
    <div id="help-list"></div>
    <div class="sheet-foot"><button id="help-done"></button></div>
  </div>
</div>
<div id="style-modal" class="modal" hidden>
  <div class="sheet" role="dialog" aria-modal="true">
    <div class="sheet-head"><strong id="style-title"></strong><button id="style-close" title="Close">×</button></div>
    <p class="hint" id="style-hint"></p>
    <div class="style-row"><span id="style-line-label"></span><input id="style-line" type="range" min="1.2" max="2.4" step="0.1" value="1.6"></div>
    <div class="style-row"><span id="style-margin-label"></span><input id="style-margin" type="range" min="0" max="20" step="1" value="8"></div>
    <div class="style-row"><span id="style-font-label"></span>
      <select id="style-font"><option value="system"></option><option value="serif"></option><option value="sans"></option></select></div>
    <div class="sheet-foot"><button id="style-reset"></button><button id="style-done"></button></div>
  </div>
</div>
<div id="note-modal" class="modal" hidden>
  <div class="sheet" role="dialog" aria-modal="true">
    <div class="sheet-head"><strong id="note-title"></strong><button id="note-close" title="Close">×</button></div>
    <p class="hint" id="note-hint"></p>
    <textarea id="note-input" placeholder=""></textarea>
    <div class="sheet-foot">
      <button id="note-cancel"></button><button id="note-save"></button>
    </div>
  </div>
</div>
<div id="note-pop" hidden><button id="note-pop-close" title="Close">×</button><span id="note-pop-text"></span></div>
<button id="sel-note" hidden></button>
<div id="toast" hidden></div>''';
