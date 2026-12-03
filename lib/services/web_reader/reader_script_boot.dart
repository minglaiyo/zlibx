// Part C of the reader page's script (see web_reader_page.dart):
// paging / key dispatch, the table of contents, `RangeSlice` /
// `RangeFile` (HTTP Range chunking), whole-book download, the view
// and the top-level startup flow.
//
// A raw string: `$` and backslashes are JavaScript here, not Dart.
// Concatenated after [readerScriptCore] and [readerScriptAnnotations]
// into a single `<script type="module">` by [buildReaderPage]; the
// three parts share one module scope, so they must never be reordered
// or split across script tags.

const String readerScriptBoot = r'''const prev = () => view && view.prev();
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
    // Book scripts never run: a book is untrusted third-party
    // content, so a script resource from the book is refused here.
    // (Inline scripts inside a chapter never reach this event; the
    // vendored loader injects a script-src 'none' meta into each
    // book document to stop those.)
    if (e.detail && e.detail.isScript) e.detail.allow = false;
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
