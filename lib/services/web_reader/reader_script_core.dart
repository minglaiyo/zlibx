/// Part A of the reader page's script (see web_reader_page.dart):
/// config / i18n / store, theme / font size / typography, the shortcut
/// system and the typography panel.
///
/// A raw string: `$` and backslashes are JavaScript here, not Dart.
/// Concatenated with [readerScriptAnnotations] and [readerScriptBoot],
/// in that order, into a single `<script type="module">` by
/// [buildReaderPage]; the three parts share one module scope, so they
/// must never be reordered or split across script tags.

const String readerScriptCore = r'''const CFG = window.__ZLIBX;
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
''';
