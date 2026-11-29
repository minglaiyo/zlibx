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
// The script lives in a raw string ([_readerScript]) so JavaScript needs
// no Dart escaping; only the per-book values are interpolated, through
// a small config <script>.
import 'dart:convert';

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
  return '''<!DOCTYPE html>
<html lang="zh">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${escapeHtml(title)}</title>
<style>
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
</style>
</head>
<body>
<div id="app">
  <div id="bar">
    <button id="btn-keys" title="Shortcuts">⌨</button>
    <button id="btn-style" title="Typography">Aa</button>
    <button id="btn-toc" title="Contents">☰</button>
    <button id="btn-notes" title="Annotations">✎</button>
    <div class="title">${escapeHtml(title)}</div>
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
<div id="toast" hidden></div>
<script>window.__ZLIBX = { url: ${_jsString('/book/$index')}, key: ${_jsString(bookKey)} };</script>
<script type="module">
$_readerScript
</script>
</body>
</html>''';
}

/// The reader page's script (see the file header). A raw string: `$`
/// and backslashes are JavaScript here, not Dart.
const String _readerScript = r'''const CFG = window.__ZLIBX;
const BOOK_URL = CFG.url;
const BOOK_KEY = CFG.key;
const POS_KEY = 'zlibx:pos:' + BOOK_KEY;
const FONT_KEY = 'zlibx:font';
const THEME_KEY = 'zlibx:theme';
const STYLE_KEY = 'zlibx:style:' + BOOK_KEY;
const NOTE_KEY = 'zlibx:notes:' + BOOK_KEY;

// ── Large-book loading ──
// Books below LAZY_MIN are fetched whole (one request beats many).
// Bigger zip/PDB-based books (epub, cbz, mobi, azw3) are NOT
// downloaded up front: the reader gets a file-like object that pulls
// byte ranges on demand, so a 300 MB comic opens as soon as its
// directory has been read and only the pages you turn to are fetched.
const LAZY_MIN = 8 * 1024 * 1024;
const BLOCK = 256 * 1024;
const MAX_BLOCKS = 48; // ~12 MB of cached blocks
const LAZY_EXT = new Set(['epub', 'cbz', 'mobi', 'azw3', 'azw']);

const zh = /^zh/i.test(navigator.language || '');
const T = zh ? {
  loading: '正在加载', opening: '正在打开…', parsing: '正在解析…',
  noLib: '阅读器组件未安装（assets/web-reader/ 为空），见 VENDORED.md。',
  loadFail: '无法加载这本书', openFail: '无法打开这本书',
} : {
  loading: 'Loading', opening: 'Opening…', parsing: 'Parsing…',
  noLib: 'Reader library is not installed (assets/web-reader/ is empty). See VENDORED.md.',
  loadFail: 'Could not load this book', openFail: 'Could not open this book',
};

// localStorage can be missing or full (private mode): never let that
// break reading.
const store = {
  get(k) { try { return localStorage.getItem(k); } catch (e) { return null; } },
  set(k, v) { try { localStorage.setItem(k, v); } catch (e) { /* noop */ } },
  remove(k) { try { localStorage.removeItem(k); } catch (e) { /* noop */ } },
};

const $ = (id) => document.getElementById(id);
const status = $('status');
let fatal = false;
const say = (msg) => { status.hidden = false; status.textContent = msg; };
const fail = (msg) => { fatal = true; say(msg); };
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const fmtMB = (n) => (n / 1048576).toFixed(n >= 10485760 ? 0 : 1) + ' MB';

// ── Theme ──
let theme = store.get(THEME_KEY) ||
  (matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light');
const applyTheme = () => {
  document.documentElement.dataset.theme = theme;
  applyStyle();
};
$('btn-theme').onclick = () => {
  theme = theme === 'dark' ? 'light' : 'dark';
  store.set(THEME_KEY, theme);
  applyTheme();
};

// ── Font size ──
let fontPct = Math.min(250, Math.max(60, parseInt(store.get(FONT_KEY) || '100', 10) || 100));
$('btn-font-').onclick = () => { fontPct = Math.max(60, fontPct - 10); store.set(FONT_KEY, String(fontPct)); applyStyle(); };
$('btn-font+').onclick = () => { fontPct = Math.min(250, fontPct + 10); store.set(FONT_KEY, String(fontPct)); applyStyle(); };

// ── Typography (per book) ──
const FONT_FAMILIES = {
  system: 'system-ui, -apple-system, "Segoe UI", "PingFang SC", "Microsoft YaHei", sans-serif',
  serif: 'Georgia, "Songti SC", "SimSun", serif',
  sans: 'Arial, "PingFang SC", "Microsoft YaHei", sans-serif',
};
function loadStyle() {
  let saved = null;
  try { saved = JSON.parse(store.get(STYLE_KEY) || 'null'); } catch (e) { /* noop */ }
  const out = { lineHeight: 1.6, margin: 8, font: 'system' };
  if (!saved || typeof saved !== 'object') return out;
  const lh = parseFloat(saved.lineHeight);
  if (lh >= 1.2 && lh <= 2.4) out.lineHeight = lh;
  const m = parseInt(saved.margin, 10);
  if (!isNaN(m) && m >= 0 && m <= 20) out.margin = m;
  if (FONT_FAMILIES[saved.font]) out.font = saved.font;
  return out;
}
let type = loadStyle();
function saveStyle() { store.set(STYLE_KEY, JSON.stringify(type)); }

let view = null;
function applyStyle() {
  if (!view || !view.renderer) return;
  const dark = theme === 'dark';
  const css = 'html{color:' + (dark ? '#d9d9d6' : '#1d1d1f') + '!important;background:' +
    (dark ? '#16181a' : '#fbfaf7') + '!important;font-size:' + fontPct + '%!important;' +
    'line-height:' + type.lineHeight + '!important;font-family:' + FONT_FAMILIES[type.font] + '!important;}' +
    'body{padding-left:' + type.margin + '%!important;padding-right:' + type.margin + '%!important;}' +
    'a{color:' + (dark ? '#7fc29b' : '#2f6f4f') + '!important;}';
  try { view.renderer.setStyles(css); } catch (e) { /* noop */ }
}

// ── Customizable keyboard shortcuts ──
// Stored as { actionId: ["Ctrl+K", ...] } in localStorage. An action
// may have several keys; one key always belongs to at most one action
// (binding it elsewhere removes the earlier assignment).
const KEYS_KEY = 'zlibx:keys:v1';
const K = zh ? {
  prev: '上一页', next: '下一页', fontMinus: '缩小字号', fontPlus: '放大字号',
  theme: '切换主题', toc: '切换目录', begin: '跳到开头', end: '跳到结尾',
  help: '快捷键速查表', fullscreen: '全屏沉浸',
  title: '键盘快捷键',
  hint: '点击按键后直接按下新组合；Esc 取消，Delete 删除。按 ? 查看速查表。浏览器保留的组合键（如 Ctrl+T）无法覆盖。',
  press: '按下按键…', add: '添加', reset: '恢复默认', done: '完成',
  removed: '已从「', removedEnd: '」移除该快捷键', resetDone: '已恢复默认快捷键',
  shortcuts: '自定义快捷键',
  scopeLabel: '生效范围', scopeBook: '仅这本书', scopeGlobal: '所有书',
  helpTitle: '快捷键速查表', helpHint: '按 Esc 关闭；在 ⌨ 面板中可以修改。', unbound: '未绑定',
  styleTitle: '排版设置', styleHint: '仅影响当前书的显示，设置保存在浏览器里。',
  lineHeight: '行距', margin: '页边距', fontFamily: '字体',
  fontSystem: '系统', fontSerif: '衬线', fontSans: '无衬线',
  progress: '点击跳转到指定位置', fullscreenTip: '全屏 / 退出全屏', styleTip: '排版设置',
  fullscreenHint: '沉浸模式：鼠标移到屏幕顶部或底部可显示工具栏，翻页不会显示',
  notes: '标注列表', notesEmpty: '还没有标注。在正文里选中文字，点“＋ 标注”即可添加。',
  noteTip: '点击侧栏条目只预览内容，不会跳转页面。', annotate: '＋ 标注',
  notePlaceholder: '写点批注（可留空）', noteSave: '保存', noteCancel: '取消',
  noteAdded: '已添加标注', noteDeleted: '已删除标注', noteDelete: '删除标注',
  noteHint: '沉浸模式下点旁批不会显示界面；按 ← → 翻页',
} : {
  prev: 'Previous page', next: 'Next page', fontMinus: 'Smaller font', fontPlus: 'Larger font',
  theme: 'Toggle theme', toc: 'Toggle contents', begin: 'Go to beginning', end: 'Go to end',
  help: 'Shortcut cheat sheet', fullscreen: 'Immersive fullscreen',
  title: 'Keyboard shortcuts',
  hint: 'Click a key, then press a new combination. Esc cancels, Delete removes. Press ? for the cheat sheet. Combinations reserved by the browser (e.g. Ctrl+T) cannot be overridden.',
  press: 'Press a key…', add: 'Add', reset: 'Reset to defaults', done: 'Done',
  removed: 'Removed from ', removedEnd: '', resetDone: 'Shortcuts reset to defaults',
  shortcuts: 'Customize shortcuts',
  scopeLabel: 'Apply to', scopeBook: 'This book only', scopeGlobal: 'All books',
  helpTitle: 'Shortcut cheat sheet', helpHint: 'Press Esc to close; edit bindings in the ⌨ panel.', unbound: 'Unbound',
  styleTitle: 'Typography', styleHint: 'Affects this reader only; saved in this browser.',
  lineHeight: 'Line height', margin: 'Page margin', fontFamily: 'Font family',
  fontSystem: 'System', fontSerif: 'Serif', fontSans: 'Sans',
  progress: 'Click to jump to a position', fullscreenTip: 'Enter / exit fullscreen', styleTip: 'Typography settings',
  fullscreenHint: 'Immersive mode: move the pointer to the top or bottom edge to show controls; paging keeps them hidden',
  notes: 'Annotations', notesEmpty: 'No annotations yet. Select text in the book, then tap “＋ Note”.',
  noteTip: 'Clicking a list item previews its content only — it never jumps to another page.',
  annotate: '＋ Note', notePlaceholder: 'Add a note (optional)', noteSave: 'Save', noteCancel: 'Cancel',
  noteAdded: 'Annotation added', noteDeleted: 'Annotation deleted', noteDelete: 'Delete annotation',
  noteHint: 'Tapping a marginal note stays hidden in immersive mode; use ← → to page',
};
const ACTIONS = [
  { id: 'prev', label: K.prev, def: ['ArrowLeft', 'PageUp'] },
  { id: 'next', label: K.next, def: ['ArrowRight', 'PageDown', 'Space'] },
  { id: 'font-', label: K.fontMinus, def: ['-'] },
  { id: 'font+', label: K.fontPlus, def: ['='] },
  { id: 'theme', label: K.theme, def: ['T'] },
  { id: 'toc', label: K.toc, def: ['F9'] },
  { id: 'begin', label: K.begin, def: ['Home'] },
  { id: 'end', label: K.end, def: ['End'] },
  { id: 'help', label: K.help, def: ['Shift+?'] },
  { id: 'fullscreen', label: K.fullscreen, def: ['F'] },
];

const COMBO_RE = /^(?:(?:Ctrl|Alt|Shift|Meta)\+)*[^+]+$/;
function comboOf(e) {
  if (['Control', 'Alt', 'Shift', 'Meta'].includes(e.key)) return null;
  let k = e.key === ' ' ? 'Space' : (e.key.length === 1 ? e.key.toUpperCase() : e.key);
  if (e.code === 'Slash' && e.shiftKey) k = '?'; // Shift+/ is ? on most layouts
  const parts = [];
  if (e.ctrlKey) parts.push('Ctrl');
  if (e.altKey) parts.push('Alt');
  if (e.shiftKey) parts.push('Shift');
  if (e.metaKey) parts.push('Meta');
  parts.push(k);
  return parts.join('+');
}
function displayCombo(combo) {
  const names = {
    ArrowLeft: '←', ArrowRight: '→', ArrowUp: '↑', ArrowDown: '↓',
    PageUp: 'PgUp', PageDown: 'PgDn', Space: zh ? '空格' : 'Space',
    Escape: 'Esc', Meta: 'Win', Delete: 'Del',
  };
  return combo.split('+').map((p) => names[p] || p).join('+');
}
function defaultBindings() {
  const out = {};
  for (const a of ACTIONS) out[a.id] = a.def.slice();
  return out;
}
const BOOK_KEYS_KEY = KEYS_KEY + ':' + BOOK_KEY;
function loadBindings(key) {
  let saved = null;
  try { saved = JSON.parse(store.get(key) || 'null'); } catch (e) { /* noop */ }
  const out = defaultBindings();
  if (!saved || typeof saved !== 'object') return out;
  for (const a of ACTIONS) {
    const v = saved[a.id];
    if (v === undefined) continue;
    // Explicit [] means "unbound"; malformed entries fall back to [].
    out[a.id] = Array.isArray(v)
      ? v.filter((x) => typeof x === 'string' && COMBO_RE.test(x)).slice(0, 8)
      : [];
  }
  return out;
}
// Edits affect this book by default; a book with no override inherits
// the global map until the user saves or switches scope.
let scope = 'book';
let bindings = store.get(BOOK_KEYS_KEY) !== null
  ? loadBindings(BOOK_KEYS_KEY)
  : loadBindings(KEYS_KEY);
const keyMap = new Map();
function rebuildKeyMap() {
  keyMap.clear();
  for (const a of ACTIONS) {
    for (const combo of bindings[a.id] || []) if (!keyMap.has(combo)) keyMap.set(combo, a.id);
  }
}
function saveBindings() {
  if (scope === 'global') store.remove(BOOK_KEYS_KEY);
  store.set(scope === 'book' ? BOOK_KEYS_KEY : KEYS_KEY, JSON.stringify(bindings));
  rebuildKeyMap();
}
rebuildKeyMap();

let toastTimer = 0;
function toast(msg) {
  const el = $('toast');
  el.textContent = msg;
  el.hidden = false;
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => { el.hidden = true; }, 2400);
}
function setBinding(id, idx, combo) {
  let removedFrom = null;
  for (const a of ACTIONS) {
    const i = (bindings[a.id] || []).indexOf(combo);
    if (i < 0) continue;
    bindings[a.id].splice(i, 1);
    if (a.id === id && idx > i) idx--;
    else if (a.id !== id) removedFrom = a.label;
  }
  const target = bindings[id];
  if (idx >= 0 && idx < target.length) target[idx] = combo;
  else target.push(combo);
  saveBindings();
  if (removedFrom) toast(K.removed + removedFrom + K.removedEnd);
}

let capture = null; // { id, idx, btn } — idx -1 means "add a new key"
function renderKeys() {
  const list = $('keys-list');
  list.textContent = '';
  for (const a of ACTIONS) {
    const row = document.createElement('div');
    row.className = 'key-row';
    const label = document.createElement('span');
    label.textContent = a.label;
    const wrap = document.createElement('span');
    wrap.className = 'key-chips';
    (bindings[a.id] || []).forEach((combo, idx) => {
      const b = document.createElement('button');
      b.className = 'key-chip';
      b.textContent = displayCombo(combo);
      b.onclick = () => startCapture(a.id, idx, b);
      wrap.appendChild(b);
    });
    const add = document.createElement('button');
    add.className = 'key-add';
    add.textContent = '+';
    add.title = K.add;
    add.onclick = () => startCapture(a.id, -1, add);
    wrap.appendChild(add);
    row.appendChild(label);
    row.appendChild(wrap);
    list.appendChild(row);
  }
}
function startCapture(id, idx, btn) {
  if (capture) endCapture(); // restores the previously clicked button
  capture = { id, idx, btn };
  btn.classList.add('recording');
  btn.textContent = K.press;
}
function endCapture() {
  if (!capture) return;
  const { btn, id, idx } = capture;
  capture = null;
  btn.classList.remove('recording');
  btn.textContent = idx >= 0 ? displayCombo((bindings[id] || [])[idx] || '') : '+';
}
function closeAllModals() {
  if (capture) endCapture();
  $('keys-modal').hidden = true;
  $('help-modal').hidden = true;
  $('style-modal').hidden = true;
  $('note-modal').hidden = true;
  closeNotePop();
  hideSelButton();
}
function openKeys() {
  closeAllModals();
  $('keys-scope').value = scope;
  renderKeys();
  $('keys-modal').hidden = false;
  revealChrome();
}
function closeKeys() {
  if (capture) endCapture();
  $('keys-modal').hidden = true;
  releaseChrome();
}
function renderHelp() {
  const list = $('help-list');
  list.textContent = '';
  for (const a of ACTIONS) {
    const row = document.createElement('div');
    row.className = 'key-row';
    const label = document.createElement('span');
    label.textContent = a.label;
    const wrap = document.createElement('span');
    wrap.className = 'key-chips';
    const keys = bindings[a.id] || [];
    if (!keys.length) {
      const none = document.createElement('span');
      none.className = 'ts';
      none.textContent = K.unbound;
      wrap.appendChild(none);
    } else {
      for (const combo of keys) {
        const s = document.createElement('span');
        s.className = 'key-chip static';
        s.textContent = displayCombo(combo);
        wrap.appendChild(s);
      }
    }
    row.appendChild(label);
    row.appendChild(wrap);
    list.appendChild(row);
  }
}
function toggleHelp() {
  if (!$('help-modal').hidden) { closeHelp(); return; }
  closeAllModals();
  renderHelp();
  $('help-modal').hidden = false;
  revealChrome();
}
function closeHelp() { $('help-modal').hidden = true; releaseChrome(); }
$('btn-keys').title = K.shortcuts;
$('keys-title').textContent = K.title;
$('keys-hint').textContent = K.hint;
$('keys-reset').textContent = K.reset;
$('keys-done').textContent = K.done;
$('keys-scope-label').textContent = K.scopeLabel;
$('keys-scope').options[0].textContent = K.scopeBook;
$('keys-scope').options[1].textContent = K.scopeGlobal;
$('btn-keys').onclick = openKeys;
$('keys-close').onclick = closeKeys;
$('keys-done').onclick = closeKeys;
$('keys-modal').onclick = (e) => { if (e.target === $('keys-modal')) closeKeys(); };
$('keys-scope').onchange = () => {
  if (capture) endCapture();
  scope = $('keys-scope').value;
  bindings = scope === 'book' && store.get(BOOK_KEYS_KEY) === null
    ? loadBindings(KEYS_KEY)
    : loadBindings(scope === 'book' ? BOOK_KEYS_KEY : KEYS_KEY);
  saveBindings();
  renderKeys();
};
$('keys-reset').onclick = () => {
  if (capture) endCapture();
  bindings = defaultBindings();
  saveBindings();
  renderKeys();
  toast(K.resetDone);
};
$('help-title').textContent = K.helpTitle;
$('help-hint').textContent = K.helpHint;
$('help-done').textContent = K.done;
$('help-close').onclick = closeHelp;
$('help-done').onclick = closeHelp;
$('help-modal').onclick = (e) => { if (e.target === $('help-modal')) closeHelp(); };

// ── Typography panel ──
function openStyle() {
  closeAllModals();
  $('style-line').value = String(type.lineHeight);
  $('style-margin').value = String(type.margin);
  $('style-font').value = type.font;
  $('style-modal').hidden = false;
  revealChrome();
}
function closeStyle() { $('style-modal').hidden = true; releaseChrome(); }
function applyStyleForm() {
  type.lineHeight = parseFloat($('style-line').value);
  type.margin = parseInt($('style-margin').value, 10);
  type.font = $('style-font').value;
  saveStyle();
  applyStyle();
}
$('style-title').textContent = K.styleTitle;
$('style-hint').textContent = K.styleHint;
$('style-line-label').textContent = K.lineHeight;
$('style-margin-label').textContent = K.margin;
$('style-font-label').textContent = K.fontFamily;
$('style-font').options[0].textContent = K.fontSystem;
$('style-font').options[1].textContent = K.fontSerif;
$('style-font').options[2].textContent = K.fontSans;
$('style-reset').textContent = K.reset;
$('style-done').textContent = K.done;
$('btn-style').title = K.styleTip;
$('btn-style').onclick = openStyle;
$('style-close').onclick = closeStyle;
$('style-done').onclick = closeStyle;
$('style-modal').onclick = (e) => { if (e.target === $('style-modal')) closeStyle(); };
$('style-line').oninput = applyStyleForm;
$('style-margin').oninput = applyStyleForm;
$('style-font').onchange = applyStyleForm;
$('style-reset').onclick = () => {
  type = { lineHeight: 1.6, margin: 8, font: 'system' };
  saveStyle();
  applyStyle();
  openStyle();
  toast(K.resetDone);
};

// ── Annotations ──
// Stored per book as CFI-backed entries. The sidebar only PREVIEWS a note:
// it never calls view.showAnnotation()/goTo(), so clicking an item does not
// move the reading position. Highlights on the currently rendered pages are
// drawn in place through foliate-js's addAnnotation().
let Overlayer = null;
let lastMouseX = 0, lastMouseY = 0;
let pendingSel = null;
const docIndex = new WeakMap();
function loadNotes() {
  let saved = null;
  try { saved = JSON.parse(store.get(NOTE_KEY) || 'null'); } catch (e) { /* noop */ }
  if (!Array.isArray(saved)) return [];
  return saved.filter((n) => n && typeof n.value === 'string' && n.value)
    .slice(0, 500)
    .map((n, i) => ({
      id: typeof n.id === 'string' ? n.id : 'n' + i,
      value: n.value,
      text: typeof n.text === 'string' ? n.text : '',
      note: typeof n.note === 'string' ? n.note : '',
      color: typeof n.color === 'string' && /^#[0-9a-f]{3,8}$/i.test(n.color)
        ? n.color : '#e0a92e',
    }));
}
let notes = loadNotes();
function saveNotes() { store.set(NOTE_KEY, JSON.stringify(notes)); }
function noteById(id) { return notes.find((n) => n.id === id); }
function rectInPage(rect, doc) {
  const frame = doc && doc.defaultView && doc.defaultView.frameElement;
  if (!frame) return rect;
  const fr = frame.getBoundingClientRect();
  return { left: rect.left + fr.left, top: rect.top + fr.top,
    right: rect.right + fr.left, bottom: rect.bottom + fr.top };
}
function showNotePop(note, rect) {
  const pop = $('note-pop');
  $('note-pop-text').textContent = note.note
    ? note.note + '\n\n“' + note.text + '”'
    : (note.text || note.value);
  pop.hidden = false;
  const w = pop.offsetWidth, h = pop.offsetHeight;
  const x = rect ? rect.left : (lastMouseX || innerWidth / 2);
  const y = rect ? rect.bottom : (lastMouseY || innerHeight / 2);
  pop.style.left = Math.max(8, Math.min(innerWidth - w - 8, x)) + 'px';
  pop.style.top = Math.max(8, Math.min(innerHeight - h - 8, y)) + 'px';
}
function closeNotePop() { $('note-pop').hidden = true; }

// ── In-book marginal notes (旁批 / footnotes) ──
// Annotated classics embed inline note links (epub:type="noteref", or anchors
// whose text starts with 旁批). foliate-js navigates to the note section on
// click; instead we cancel that navigation and show the note text in place.
function isMarginalLink(a) {
  if (!a) return false;
  const type = (a.getAttribute('epub:type') || '').toLowerCase();
  if (/\b(noteref|footnote|annotation|note)\b/.test(type)) return true;
  if (a.getAttribute('role') === 'doc-noteref') return true;
  const cls = (a.className || '').toLowerCase();
  if (/(note|annotation|marginal|旁批)/.test(cls)) return true;
  return /^旁批/.test((a.textContent || '').trim());
}
function noteTextFrom(el) {
  if (!el) return '';
  // Prefer a dedicated note body when the target wraps a heading/label.
  const inner = el.querySelector && el.querySelector('.note-text, .annotation, p, div');
  const src = inner && inner.textContent.trim() ? inner : el;
  return (src.textContent || '').replace(/\s+/g, ' ').trim();
}
function resolveNoteAnchor(book, href, doc) {
  if (!book || !book.resolveHref || !href) return null;
  try {
    const resolved = book.resolveHref(href);
    if (!resolved) return null;
    // Same section as the clicked document: resolve straight into its DOM.
    if (doc && resolved.index === docIndex.get(doc) && typeof resolved.anchor === 'function') {
      const el = resolved.anchor(doc);
      if (el) return el;
    }
    return { index: resolved.index, anchor: resolved.anchor };
  } catch (e) { return null; }
}
async function loadSectionDoc(book, index) {
  if (!book || index === undefined || index === null) return null;
  const sec = book.sections && book.sections[index];
  if (!sec) return null;
  try {
    if (book.loadDocument) return await book.loadDocument(sec);
  } catch (e) { /* noop */ }
  try {
    if (book.loadText) {
      const raw = await book.loadText(sec.href);
      return new DOMParser().parseFromString(raw, 'text/html');
    }
  } catch (e) { /* noop */ }
  return null;
}
async function fetchNoteText(href, a) {
  const label = (a && (a.getAttribute('title') || a.getAttribute('aria-label'))) || '';
  const book = view && view.book;
  try {
    const [path, hash] = String(href || '').split('#');
    const doc = a && a.ownerDocument;
    const fullHref = hash ? path + '#' + hash : path;
    const r = resolveNoteAnchor(book, fullHref, doc);
    if (r && r.nodeType) return noteTextFrom(r) || label;
    if (r && book) {
      const target = await loadSectionDoc(book, r.index);
      if (target && typeof r.anchor === 'function') {
        const el = r.anchor(target);
        if (el) return noteTextFrom(el) || label;
      }
    }
  } catch (e) { /* noop */ }
  return label;
}
function onBookLink(e) {
  const d = e.detail || {};
  const a = d.a;
  if (!isMarginalLink(a)) return; // normal TOC / chapter links navigate as before
  e.preventDefault();             // foliate will NOT call goTo()
  closeKeys(); closeHelp(); closeStyle();
  const doc = a.ownerDocument;
  const rect = rectInPage(a.getBoundingClientRect(), doc);
  const chip = (a.textContent || '').replace(/\s+/g, ' ').trim();
  // Show the chip text immediately, then refine with the note's full text.
  showNotePop({ note: chip, text: '' }, rect);
  fetchNoteText(d.href, a).then((body) => {
    if (body && body !== chip) showNotePop({ note: body, text: chip }, rect);
  });
}

function renderNotes() {
  const box = $('notes');
  box.textContent = '';
  if (!notes.length) {
    const p = document.createElement('div');
    p.className = 'notes-empty';
    p.textContent = K.notesEmpty;
    box.appendChild(p);
    return;
  }
  for (const n of notes) {
    const row = document.createElement('div');
    row.className = 'note-item';
    const ex = document.createElement('span');
    ex.className = 'excerpt';
    ex.textContent = n.text || n.value;
    const nt = document.createElement('span');
    nt.className = 'note-text';
    nt.textContent = n.note;
    const del = document.createElement('button');
    del.className = 'note-del';
    del.textContent = '×';
    del.title = K.noteDelete;
    del.onclick = (e) => { e.stopPropagation(); deleteNote(n.id); };
    row.append(ex, nt, del);
    // Preview ONLY. Deliberately no view.showAnnotation() / goTo() here.
    row.onclick = () => {
      const r = row.getBoundingClientRect();
      showNotePop(n, { left: r.right + 8, bottom: r.top });
    };
    box.appendChild(row);
  }
}
function deleteNote(id) {
  const n = noteById(id);
  if (!n) return;
  notes = notes.filter((x) => x.id !== id);
  saveNotes();
  renderNotes();
  closeNotePop();
  if (view && view.deleteAnnotation) {
    try { view.deleteAnnotation(n); } catch (e) { /* noop */ }
  }
  toast(K.noteDeleted);
}
function hideSelButton() { $('sel-note').hidden = true; pendingSel = null; }
function checkSelection(doc) {
  setTimeout(() => {
    const sel = doc.getSelection && doc.getSelection();
    if (!sel || sel.isCollapsed || !sel.toString().trim()) { hideSelButton(); return; }
    const range = sel.getRangeAt(0);
    const rects = range.getClientRects();
    if (!rects.length) { hideSelButton(); return; }
    const box = rectInPage(rects[rects.length - 1], doc);
    pendingSel = { doc, range: range.cloneRange(), text: sel.toString().trim() };
    $('sel-note').textContent = K.annotate;
    $('sel-note').style.left = Math.max(8, Math.min(innerWidth - 110, box.left)) + 'px';
    $('sel-note').style.top = Math.max(8, Math.min(innerHeight - 40, box.bottom + 6)) + 'px';
    $('sel-note').hidden = false;
  }, 0);
}
function openNoteModal() {
  if (!pendingSel) return;
  const sel = pendingSel; // closeAllModals clears it; keep the selection
  closeAllModals();
  pendingSel = sel;
  closeNotePop();
  $('note-input').value = '';
  $('note-modal').hidden = false;
  revealChrome();
  $('note-input').focus();
}
function closeNoteModal() {
  $('note-modal').hidden = true;
  releaseChrome();
}
async function saveNote() {
  if (!pendingSel) return;
  const { doc, range, text } = pendingSel;
  const idx = docIndex.get(doc);
  if (idx === undefined || !view || !view.getCFI) { closeNoteModal(); return; }
  let value = '';
  try { value = view.getCFI(idx, range); } catch (e) { /* noop */ }
  if (!value) { closeNoteModal(); return; }
  const note = {
    id: 'n' + Date.now().toString(36) + Math.random().toString(36).slice(2, 6),
    value, text, note: $('note-input').value.trim(), color: '#e0a92e',
  };
  notes.push(note);
  saveNotes();
  renderNotes();
  hideSelButton();
  try { await view.addAnnotation(note); } catch (e) { /* noop */ }
  try { doc.getSelection().removeAllRanges(); } catch (e) { /* noop */ }
  closeNoteModal();
  toast(K.noteAdded);
}
function drawStoredNotes() {
  if (!view || !view.addAnnotation || !Overlayer) return;
  for (const n of notes) {
    try { view.addAnnotation(n); } catch (e) { /* noop */ }
  }
}
$('btn-notes').title = K.notes;
$('sel-note').onclick = openNoteModal;
$('note-pop-close').onclick = closeNotePop;
document.addEventListener('pointerdown', (e) => {
  if (!$('note-pop').hidden && !e.target.closest('#note-pop') && !isMarginalLink(e.target)) closeNotePop();
});
$('note-modal').onclick = (e) => { if (e.target === $('note-modal')) closeNoteModal(); };
$('note-close').onclick = closeNoteModal;
$('note-cancel').onclick = closeNoteModal;
$('note-save').onclick = saveNote;
renderNotes();

// ── Clickable progress bar ──
let progressFraction = 0;
let scrubbing = false;
function setProgress(f) {
  progressFraction = Math.max(0, Math.min(1, f));
  const pct = Math.round(progressFraction * 100);
  $('progress-fill').style.width = pct + '%';
  $('where').textContent = pct + '%';
  $('progress').setAttribute('aria-valuenow', String(pct));
}
function jumpTo(f) {
  setProgress(f);
  if (view && view.goToFraction) {
    try { view.goToFraction(progressFraction); } catch (e) { /* noop */ }
  }
}
function fractionAt(clientX) {
  const r = $('progress').getBoundingClientRect();
  return r.width ? (clientX - r.left) / r.width : 0;
}
$('progress').title = K.progress;
$('progress').addEventListener('pointerdown', (e) => {
  if (e.button !== undefined && e.button !== 0) return;
  scrubbing = true;
  const el = $('progress');
  if (el.setPointerCapture) { try { el.setPointerCapture(e.pointerId); } catch (err) { /* noop */ } }
  setProgress(fractionAt(e.clientX));
  e.preventDefault();
});
$('progress').addEventListener('pointermove', (e) => {
  if (scrubbing) setProgress(fractionAt(e.clientX));
});
$('progress').addEventListener('pointerup', (e) => {
  if (!scrubbing) return;
  scrubbing = false;
  const el = $('progress');
  if (el.releasePointerCapture) { try { el.releasePointerCapture(e.pointerId); } catch (err) { /* noop */ } }
  jumpTo(fractionAt(e.clientX));
});
$('progress').addEventListener('pointercancel', () => { scrubbing = false; });

// ── Fullscreen with auto-hiding chrome ──
$('btn-fullscreen').title = K.fullscreenTip;
$('btn-fullscreen').onclick = toggleFullscreen;
function toggleFullscreen() {
  try {
    if (document.fullscreenElement) {
      const p = document.exitFullscreen();
      if (p && p.catch) p.catch(() => {});
    } else {
      const p = document.documentElement.requestFullscreen();
      if (p && p.catch) p.catch(() => {});
    }
  } catch (e) { /* noop */ }
}
let idleTimer = 0;
let lastPointerY = -1;
let wasAtEdge = false;
let fullscreenHintShown = false;
const CHROME_EDGE = 56; // px: pointer near top/bottom reveals the controls
const inFullscreen = () => !!document.fullscreenElement;
const anyModalOpen = () =>
  !$('keys-modal').hidden || !$('help-modal').hidden ||
  !$('style-modal').hidden || !$('note-modal').hidden;
function isChromeTarget(el) {
  return !!(el && el.closest && el.closest('#bar, #foot'));
}
function pointerAtEdge() {
  return lastPointerY >= 0 &&
    (lastPointerY <= CHROME_EDGE || lastPointerY >= innerHeight - CHROME_EDGE);
}
function chromeHasKeyboardFocus() {
  const active = document.activeElement;
  if (!isChromeTarget(active) || !active.matches) return false;
  try { return active.matches(':focus-visible'); } catch (e) { return false; }
}
// Leave the edge -> hide promptly. Do NOT re-arm this on every mousemove,
// otherwise a moving pointer keeps pushing the deadline back forever.
function hideChromeSoon(delay = 600) {
  if (!inFullscreen()) return;
  clearTimeout(idleTimer);
  idleTimer = setTimeout(() => {
    if (!inFullscreen() || capture || anyModalOpen() || pointerAtEdge() ||
        chromeHasKeyboardFocus()) return;
    document.body.classList.add('idle');
  }, delay);
}
function revealChrome() {
  clearTimeout(idleTimer);
  document.body.classList.remove('idle');
  // Pointer is at an edge (or a dialog is open): stay visible, no timer.
}
function releaseChrome() {
  hideChromeSoon(600); // re-arm after a dialog closes
}
document.addEventListener('mousemove', (e) => {
  lastPointerY = e.clientY;
  lastMouseX = e.clientX;
  lastMouseY = e.clientY;
  if (!inFullscreen()) {
    clearTimeout(idleTimer);
    wasAtEdge = false;
    document.body.classList.remove('idle');
    return;
  }
  const atEdge = pointerAtEdge();
  if (atEdge) {
    wasAtEdge = true;
    revealChrome();
  } else if (wasAtEdge) {
    // Only the transition back over the book arms the hide, so further
    // movement in the middle cannot keep pushing the deadline back.
    wasAtEdge = false;
    hideChromeSoon(600);
  }
});
document.addEventListener('pointerdown', (e) => {
  // Clicking the page to turn a page must NOT reveal the chrome.
  if (inFullscreen() && (isChromeTarget(e.target) || anyModalOpen())) revealChrome();
});
document.addEventListener('focusin', (e) => {
  if (isChromeTarget(e.target) || anyModalOpen()) revealChrome();
});
document.addEventListener('focusout', () => {
  if (!pointerAtEdge()) hideChromeSoon(600);
});
document.addEventListener('fullscreenchange', () => {
  clearTimeout(idleTimer);
  lastPointerY = -1;
  wasAtEdge = false;
  if (inFullscreen()) {
    // Enter immersive mode: hide at once, except while a dialog is open.
    if (!capture && !anyModalOpen()) document.body.classList.add('idle');
    if (!fullscreenHintShown) {
      fullscreenHintShown = true;
      toast(K.fullscreenHint);
    }
  } else {
    document.body.classList.remove('idle');
  }
});
document.body.classList.remove('idle');

// ── Paging ──
const prev = () => view && view.prev();
const next = () => view && view.next();
$('btn-prev').onclick = prev;
$('btn-next').onclick = next;
function runAction(id) {
  switch (id) {
    case 'prev': prev(); break;
    case 'next': next(); break;
    case 'font-': $('btn-font-').click(); break;
    case 'font+': $('btn-font+').click(); break;
    case 'theme': $('btn-theme').click(); break;
    case 'toc': $('btn-toc').click(); break;
    case 'begin': jumpTo(0); break;
    case 'end': jumpTo(1); break;
    case 'help': toggleHelp(); break;
    case 'fullscreen': toggleFullscreen(); break;
  }
}
function onKey(e) {
  // Deliberately do not reveal the chrome here: paging shortcuts must
  // stay invisible in immersive mode even while the page is turning.
  if (e.target === $('progress')) {
    const step = e.shiftKey ? 0.1 : 0.01;
    let f = progressFraction;
    if (e.key === 'ArrowLeft' || e.key === 'ArrowDown') f -= step;
    else if (e.key === 'ArrowRight' || e.key === 'ArrowUp') f += step;
    else if (e.key === 'Home') f = 0;
    else if (e.key === 'End') f = 1;
    else return;
    e.preventDefault(); e.stopPropagation();
    jumpTo(f);
    return;
  }
  if (capture) {
    if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); endCapture(); return; }
    if (e.key === 'Delete' || e.key === 'Backspace') {
      e.preventDefault(); e.stopPropagation();
      const { id, idx } = capture;
      if (idx >= 0 && bindings[id]) bindings[id].splice(idx, 1);
      saveBindings();
      endCapture();
      renderKeys();
      return;
    }
    const combo = comboOf(e);
    if (!combo) return; // a modifier on its own: keep waiting
    e.preventDefault(); e.stopPropagation();
    const { id, idx } = capture;
    setBinding(id, idx, combo);
    endCapture();
    renderKeys();
    return;
  }
  if (!$('note-pop').hidden && e.key === 'Escape') {
    e.preventDefault(); e.stopPropagation(); closeNotePop(); return;
  }
  if (!$('help-modal').hidden) {
    if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); closeHelp(); }
    return;
  }
  if (!$('keys-modal').hidden) {
    if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); closeKeys(); }
    return; // settings open: never turn pages underneath the dialog
  }
  if (!$('note-modal').hidden) {
    if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); closeNoteModal(); }
    else if ((e.ctrlKey || e.metaKey) && e.key === 'Enter') {
      e.preventDefault(); e.stopPropagation(); saveNote();
    }
    return;
  }
  if (!$('style-modal').hidden) {
    if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); closeStyle(); }
    return;
  }
  const id = keyMap.get(comboOf(e));
  if (!id) return;
  e.preventDefault();
  e.stopPropagation();
  runAction(id);
}
// Capture phase: our bindings win over any listener inside foliate-js.
addEventListener('keydown', onKey, true);

// ── Contents ──
$('btn-toc').onclick = () => {
  const show = $('toc').hidden;
  $('notes').hidden = true;
  $('toc').hidden = !show;
  closeNotePop();
};
$('btn-notes').onclick = () => {
  const show = $('notes').hidden;
  $('toc').hidden = true;
  $('notes').hidden = !show;
  closeNotePop();
  if (show) renderNotes();
};
function renderToc(items, depth = 0) {
  const nav = $('toc');
  for (const item of items || []) {
    const a = document.createElement('a');
    a.textContent = item.label || '';
    a.href = '#';
    if (depth) a.className = 'sub';
    a.onclick = (e) => { e.preventDefault(); view.goTo(item.href); };
    nav.appendChild(a);
    if (item.subitems) renderToc(item.subitems, depth + 1);
  }
}

// ── A file-like object backed by HTTP Range requests ──
// foliate-js (and the zip.js inside it) only ever call size, name,
// type, slice(a, b).arrayBuffer() and arrayBuffer() on the book, so
// this is enough to stand in for a File without holding the book.
const clampIndex = (v, size, dflt) =>
  v === undefined ? dflt : v < 0 ? Math.max(0, size + v) : Math.min(v, size);

class RangeSlice {
  constructor(file, start, end) { this.file = file; this.start = start; this.end = end; }
  get size() { return this.end - this.start; }
  get type() { return ''; }
  slice(a, b) {
    const s = clampIndex(a, this.size, 0);
    const e = clampIndex(b, this.size, this.size);
    return new RangeSlice(this.file, this.start + s, this.start + Math.max(s, e));
  }
  arrayBuffer() { return this.file.read(this.start, this.end); }
  async text() { return new TextDecoder().decode(await this.arrayBuffer()); }
}

class RangeFile {
  constructor(url, size, name, type) {
    this.url = url; this.size = size; this.name = name; this.type = type;
    this.blocks = new Map();   // block index -> Uint8Array, in LRU order
    this.pending = new Map();  // block index -> Promise<Uint8Array>
  }
  slice(a, b) {
    const s = clampIndex(a, this.size, 0);
    const e = clampIndex(b, this.size, this.size);
    return new RangeSlice(this, s, Math.max(s, e));
  }
  arrayBuffer() { return this.read(0, this.size); }
  async text() { return new TextDecoder().decode(await this.arrayBuffer()); }

  async read(start, end) {
    if (end <= start) return new ArrayBuffer(0);
    // A big read goes straight through; only small, repeated reads
    // (zip headers, directory, 64 KB inflate chunks) use the cache.
    if (end - start >= BLOCK * 4) return this.fetchRange(start, end);
    const first = Math.floor(start / BLOCK);
    const last = Math.floor((end - 1) / BLOCK);
    const wanted = [];
    for (let i = first; i <= last; i++) wanted.push(this.block(i));
    const parts = await Promise.all(wanted);
    const out = new Uint8Array(end - start);
    let pos = 0;
    for (let i = first; i <= last; i++) {
      const blk = parts[i - first];
      const base = i * BLOCK;
      const from = Math.max(start, base) - base;
      const to = Math.min(end, base + blk.length) - base;
      out.set(blk.subarray(from, to), pos);
      pos += to - from;
    }
    return out.buffer;
  }

  block(i) {
    const hit = this.blocks.get(i);
    if (hit) { this.blocks.delete(i); this.blocks.set(i, hit); return Promise.resolve(hit); }
    let p = this.pending.get(i);
    if (!p) {
      const s = i * BLOCK;
      const e = Math.min(this.size, s + BLOCK);
      p = this.fetchRange(s, e).then((buf) => {
        const u = new Uint8Array(buf);
        this.blocks.set(i, u);
        while (this.blocks.size > MAX_BLOCKS) this.blocks.delete(this.blocks.keys().next().value);
        this.pending.delete(i);
        return u;
      }, (err) => { this.pending.delete(i); throw err; });
      this.pending.set(i, p);
    }
    return p;
  }

  async fetchRange(start, end) {
    for (let attempt = 0; ; attempt++) {
      try {
        const r = await fetch(this.url, { headers: { Range: 'bytes=' + start + '-' + (end - 1) } });
        if (r.status !== 206) throw new Error('range ' + r.status);
        const buf = await r.arrayBuffer();
        if (buf.byteLength !== end - start) throw new Error('short read');
        return buf;
      } catch (e) {
        // The phone may be mid-wifi-hiccup: a couple of quick retries.
        if (attempt >= 2) throw e;
        await sleep(250 * (attempt + 1));
      }
    }
  }
}

// ── Whole-book download, with a progress readout ──
async function readWithProgress(resp, total, type) {
  if (!resp.body || !resp.body.getReader) return resp.blob();
  const reader = resp.body.getReader();
  const chunks = [];
  let got = 0;
  let last = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    chunks.push(value);
    got += value.length;
    const now = performance.now();
    if (now - last > 120) {
      last = now;
      say(T.loading + ' ' + (total ? Math.floor(got * 100 / total) + '% (' + fmtMB(got) + ' / ' + fmtMB(total) + ')' : fmtMB(got)));
    }
  }
  return new Blob(chunks, { type });
}

// A 1-byte Range probe: tells us the size and whether the server can
// do ranges, without committing to a full download.
async function probe() {
  const r = await fetch(BOOK_URL, { headers: { Range: 'bytes=0-0' } });
  const name = r.headers.get('X-Book-Name') || 'book';
  const type = r.headers.get('Content-Type') || '';
  if (r.status === 206) {
    const m = /\/(\d+)\s*$/.exec(r.headers.get('Content-Range') || '');
    try { await r.arrayBuffer(); } catch (e) { /* noop */ }
    return { ranged: !!m, total: m ? parseInt(m[1], 10) : 0, name, type, response: null };
  }
  if (r.ok) {
    // No Range support: this response already IS the whole book.
    return { ranged: false, total: 0, name, type, response: r };
  }
  const err = new Error('book ' + r.status);
  err.status = r.status;
  throw err;
}

async function fetchWhole(info) {
  const resp = info.response || await fetch(BOOK_URL);
  if (!resp.ok) { const err = new Error('book ' + resp.status); err.status = resp.status; throw err; }
  const total = info.total || parseInt(resp.headers.get('Content-Length') || '0', 10) || 0;
  say(T.loading + ' …');
  const blob = await readWithProgress(resp, total, info.type);
  say(T.parsing);
  return new File([blob], info.name, { type: info.type });
}

// ── View ──
function makeView() {
  const v = document.createElement('foliate-view');
  $('stage').appendChild(v);
  v.addEventListener('relocate', (e) => {
    const d = e.detail || {};
    if (d.cfi) store.set(POS_KEY, d.cfi);
    if (typeof d.fraction === 'number') setProgress(d.fraction);
    drawStoredNotes();
  });
  v.addEventListener('link', onBookLink);
  v.addEventListener('load', (e) => {
    // Shortcuts must also work while focus is inside the book iframe.
    const doc = e.detail && e.detail.doc;
    if (doc) {
      docIndex.set(doc, e.detail.index);
      doc.addEventListener('keydown', onKey, true);
      doc.addEventListener('mouseup', () => checkSelection(doc));
      doc.addEventListener('keyup', () => checkSelection(doc));
    }
    drawStoredNotes();
  });
  v.addEventListener('draw-annotation', (e) => {
    const d = e.detail || {};
    if (!Overlayer || typeof d.draw !== 'function') return;
    const color = (d.annotation && d.annotation.color) || '#e0a92e';
    d.draw(Overlayer.highlight, { color });
  });
  v.addEventListener('show-annotation', (e) => {
    const d = e.detail || {};
    const note = notes.find((n) => n.value === d.value);
    if (!note) return;
    let rect = null;
    if (d.range && d.range.getBoundingClientRect) {
      const doc = d.range.startContainer && d.range.startContainer.ownerDocument;
      rect = rectInPage(d.range.getBoundingClientRect(), doc);
    }
    // Preview in place only — never jump to the annotation's page.
    showNotePop(note, rect);
  });
  view = v;
  return v;
}

function dropView() {
  if (!view) return;
  try { if (view.close) view.close(); } catch (e) { /* noop */ }
  try { view.remove(); } catch (e) { /* noop */ }
  view = null;
}

async function openBook(file) {
  const v = makeView();
  await v.open(file);
}

async function finishOpen() {
  status.hidden = true;
  $('toc').textContent = '';
  renderToc(view.book && view.book.toc);
  applyTheme();
  const saved = store.get(POS_KEY);
  if (saved) { try { await view.goTo(saved); } catch (e) { await view.goToFraction(0); } }
  else { await view.goToFraction(0); }
}

// ── Boot ──
try {
  try {
    await import('/reader-assets/view.js');
  } catch (e) {
    fail(T.noLib);
    throw e;
  }
  try {
    Overlayer = (await import('/reader-assets/overlayer.js')).Overlayer;
  } catch (e) { /* annotations still list/preview without drawn highlights */ }

  let info;
  try {
    info = await probe();
  } catch (e) {
    fail(T.loadFail + (e.status ? ' (' + e.status + ')' : ''));
    throw e;
  }

  const ext = ((info.name.split('.').pop()) || '').toLowerCase();
  let opened = false;
  if (info.ranged && info.total >= LAZY_MIN && LAZY_EXT.has(ext)) {
    say(T.opening);
    try {
      await openBook(new RangeFile(BOOK_URL, info.total, info.name, info.type));
      opened = true;
    } catch (e) {
      // Lazy reading is an optimisation: whatever went wrong, the
      // plain full download below is the safe path.
      console.warn('lazy open failed, falling back to a full download', e);
      dropView();
    }
  }
  if (!opened) {
    let file;
    try {
      file = await fetchWhole(info);
    } catch (e) {
      fail(T.loadFail + (e.status ? ' (' + e.status + ')' : ''));
      throw e;
    }
    await openBook(file);
  }
  await finishOpen();
} catch (e) {
  console.error(e);
  if (!fatal) fail(T.openFail);
}
''';
