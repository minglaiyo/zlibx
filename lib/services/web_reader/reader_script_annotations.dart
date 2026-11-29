/// Part B of the reader page's script (see web_reader_page.dart):
/// the annotation system, the clickable progress bar, fullscreen and
/// automatic chrome hiding.
///
/// A raw string: `$` and backslashes are JavaScript here, not Dart.
/// Concatenated after [readerScriptCore] and before [readerScriptBoot]
/// into a single `<script type="module">` by [buildReaderPage]; the
/// three parts share one module scope, so they must never be reordered
/// or split across script tags.

const String readerScriptAnnotations = r'''let Overlayer = null;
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
''';
