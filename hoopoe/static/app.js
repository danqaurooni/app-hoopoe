/* Hoopoe — the pages the Mac app shows inside its windows: Settings, Feedback, a voice, a context, and the sheets for a
   new voice or context. Plain JavaScript, no build step. The page is chosen by ?embed=… (see the end of the file). */
"use strict";

/* =====================================================================
   basics
   ===================================================================== */
const $ = id => document.getElementById(id);
const esc = s => String(s ?? "").replace(/[&<>"']/g, c => ({"&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;"}[c]));
let TOKEN = new URLSearchParams(location.search).get("t");
try { if (TOKEN) sessionStorage.setItem("hoopoe-token", TOKEN); else TOKEN = sessionStorage.getItem("hoopoe-token"); } catch (e) {}
const S = {wss: [], convs: [], items: {}, accent: "#2f6fed", screen: "none", tags: null, voices: [], prefs: {}, modals: [], pickFor: null, picked: []};
const ACCENTS = [["Blue", "#2f6fed"], ["Purple", "#8e4ec6"], ["Pink", "#e0457b"], ["Red", "#e5484d"], ["Orange", "#f2771a"],
  ["Yellow", "#e6b800"], ["Green", "#30a46c"], ["Teal", "#12a5a5"], ["Graphite", "#6e6e73"],
  ["Faded terracotta", "#b27a5f"], ["Dusty clay", "#9f7666"], ["Warm taupe", "#8c7a6c"], ["Muted cinnamon", "#bd8a63"], ["Ochre", "#ad8a57"], ["Soft sienna", "#a8724f"]];
/* The earth accents take a lighter shade in dark mode (the Mac app does the same), so links stay readable. */
const EARTH_DARK = {"#b27a5f": "#c9937a", "#9f7666": "#b98f7f", "#8c7a6c": "#a8978a", "#bd8a63": "#d3a27c", "#ad8a57": "#c7a673", "#a8724f": "#c28d6b"};
/* Each theme's own accent, chosen with it (the accent can be changed after). */
const THEME_ACCENT = {grey: "#2f6fed", patina: "#b27a5f", sand: "#bd8a63"};
/* ---------- icons: minimal, monochrome, original line drawings ---------- */
const P = {
  search: '<circle cx="11" cy="11" r="6.5"/><path d="M16 16l4.5 4.5"/>',
  info: '<circle cx="12" cy="12" r="8.5"/><path d="M12 11v5.5M12 7.6v.5"/>',
  plus: '<path d="M12 5v14M5 12h14"/>',
  minus: '<path d="M5 12h14"/>',
  up: '<path d="M6 15l6-6 6 6"/>',
  down: '<path d="M6 9l6 6 6-6"/>',
  flag: '<path d="M5 21V4h12l-2 4 2 4H5"/>',
  books: '<path d="M5 4h3v16H5zM10 4h3v16h-3zM15.2 5.2l2.9-.8 3.6 14.6-2.9.8z"/>',
  library: '<path d="M4 20h16M5 17V9M9 17V9M15 17V9M19 17V9M3.5 8 12 3.5 20.5 8z"/>',
  vault: '<path d="M12 3 5 8l1.5 10L12 21l5.5-3L19 8z"/><path d="M12 3v18M5 8l7 4 7-4"/>',
  globe: '<circle cx="12" cy="12" r="8.5"/><path d="M3.5 12h17M12 3.5c2.6 2.5 2.6 14.5 0 17M12 3.5c-2.6 2.5-2.6 14.5 0 17"/>',
  note: '<path d="M6 3h9l4 4v14H6zM15 3v4h4M9 12h7M9 16h5"/>',
  folder: '<path d="M3 6.5C3 5.7 3.7 5 4.5 5H9l2 2.2h8.5c.8 0 1.5.7 1.5 1.5v8.8c0 .8-.7 1.5-1.5 1.5h-15c-.8 0-1.5-.7-1.5-1.5z"/>',
  voice: '<circle cx="9" cy="8" r="3.5"/><path d="M2.5 20a6.5 6.5 0 0 1 13 0M17 6.5a4 4 0 0 1 0 5M19.5 4a7.5 7.5 0 0 1 0 10"/>',
  refresh: '<path d="M20 12a8 8 0 1 1-2.4-5.7M20 4v5h-5"/>',
  download: '<path d="M12 4v11M7 10l5 5 5-5M5 20h14"/>',
  pause: '<path d="M9 5v14M15 5v14"/>',
  play: '<path d="M8 5l11 7-11 7z"/>',
  pulse: '<path d="M3 12h4l2.5-6 5 12 2.5-6h4"/>',
  x: '<path d="M6.5 6.5l11 11M17.5 6.5l-11 11"/>',
  check: '<path d="M5 12.5l4.5 4.5L19 7.5"/>',
  export: '<path d="M12 15V4M7.5 8.5L12 4l4.5 4.5M5 14v4.5c0 .8.7 1.5 1.5 1.5h11c.8 0 1.5-.7 1.5-1.5V14"/>',
  import: '<path d="M12 4v11M7.5 10.5L12 15l4.5-4.5M5 14v4.5c0 .8.7 1.5 1.5 1.5h11c.8 0 1.5-.7 1.5-1.5V14"/>',
  trash: '<path d="M4.5 7h15M10 11v6M14 11v6M6.5 7l1 13h9l1-13M9.5 7V4h5v3"/>',
  sparkle: '<path d="M12 3.5l1.7 5.1 5.1 1.7-5.1 1.7L12 17.1l-1.7-5.1-5.1-1.7 5.1-1.7zM18.5 16l.7 2 2 .7-2 .7-.7 2-.7-2-2-.7 2-.7z"/>',
  reveal: '<path d="M3.5 12h11M11 8l4 4-4 4M19.5 4.5v15"/>',
  pdf: '<path d="M6 3h9l4 4v14H6zM15 3v4h4"/><path d="M9 14.5h6M9 17.5h4"/>',
  tag: '<path d="M3.5 3.5h7.5l9.5 9.5-7.5 7.5-9.5-9.5z"/><circle cx="8" cy="8" r="1.4"/>',
  user: '<circle cx="12" cy="8" r="4"/><path d="M4.5 20.5a7.5 7.5 0 0 1 15 0"/>',
  command: '<path d="M9 9V6.5A2.5 2.5 0 1 0 6.5 9H17.5A2.5 2.5 0 1 0 15 6.5v11a2.5 2.5 0 1 0 2.5-2.5h-11A2.5 2.5 0 1 0 9 17.5z"/>',
  history: '<circle cx="12" cy="12" r="8.5"/><path d="M12 7.5V12l3 2"/>',
  monitor: '<rect x="3" y="4.5" width="18" height="12" rx="2"/><path d="M9 20h6M12 16.5V20"/>',
  sun: '<circle cx="12" cy="12" r="3.8"/><path d="M12 3v1.8M12 19.2V21M3 12h1.8M19.2 12H21M5.6 5.6l1.3 1.3M17.1 17.1l1.3 1.3M5.6 18.4l1.3-1.3M17.1 6.9l1.3-1.3"/>',
  moon: '<path d="M19.5 14.5A8 8 0 0 1 9.5 4.5a8 8 0 1 0 10 10z"/>',
  chevronDown: '<path d="M6 9l6 6 6-6"/>',
  chevronRight: '<path d="M9 6l6 6-6 6"/>',
  archive: '<rect x="3.5" y="4.5" width="17" height="4" rx="1"/><path d="M5 8.5v10a1 1 0 0 0 1 1h12a1 1 0 0 0 1-1v-10M10 12.5h4"/>',
  lay4: '<rect x="3" y="7" width="3.5" height="10" rx="1"/><rect x="8" y="7" width="3.5" height="10" rx="1"/><rect x="13" y="7" width="3.5" height="10" rx="1"/><rect x="18" y="7" width="3" height="10" rx="1"/>',
  lay2: '<rect x="4" y="4" width="7" height="7" rx="1"/><rect x="13" y="4" width="7" height="7" rx="1"/><rect x="4" y="13" width="7" height="7" rx="1"/><rect x="13" y="13" width="7" height="7" rx="1"/>',
  lay1: '<rect x="4" y="3.5" width="16" height="3.5" rx="1"/><rect x="4" y="8.5" width="16" height="3.5" rx="1"/><rect x="4" y="13.5" width="16" height="3.5" rx="1"/><rect x="4" y="18.5" width="16" height="2.5" rx="1"/>',
  repeat: '<rect x="3.5" y="5" width="17" height="15" rx="2"/><path d="M3.5 9.5h17M8 3v4M16 3v4M9 14.5h2M13 14.5h2M9 17h2"/>',   // a calendar: Repeat is a schedule (Update index has the circular arrow)
};
function icon(name, size = 16) {
  return `<svg class="ico" width="${size}" height="${size}" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${P[name] || P.command}</svg>`;
}
function iconize(root = document) {
  root.querySelectorAll("i[data-i]").forEach(i => {
    const t = document.createElement("template");
    t.innerHTML = icon(i.dataset.i, +(i.dataset.s || 16));
    const svg = t.content.firstChild;
    if (i.className) svg.classList.add(...i.className.split(/\s+/).filter(Boolean));
    if (i.id) svg.id = i.id;
    i.replaceWith(svg);
  });
}

/* ---------- messages to the Mac app: "close", "typing"/"idle", "nav:<kind>:<id>" and others (WebPane.swift);
   anything else means "something changed, refresh your lists" ---------- */
/* Replace an element's content only when it changed: a poll that redraws the same thing leaves the page still. */
function setHTML(el, html) { if (typeof el === "string") el = $(el); if (el && el._h !== html) { el._h = html; el.innerHTML = html; } }
/* to the Mac app (its message handler, "hoopoe") */
function tell(msg) { try { const h = window.webkit.messageHandlers; h.hoopoe.postMessage(msg); return true; } catch (e) { return false; } }

/* ---------- client log (attached to problem reports) ---------- */
const LOG = [];
function clog(kind, info = {}, level = "info") {
  LOG.push({t: +(Date.now() / 1000).toFixed(3), kind, level, ...info});
  if (LOG.length > 800) LOG.splice(0, LOG.length - 800);
}
window.addEventListener("error", e => clog("js.error", {msg: e.message, src: (e.filename || "") + ":" + e.lineno}, "error"));
window.addEventListener("unhandledrejection", e => clog("js.rejection", {msg: String(e.reason && e.reason.message || e.reason)}, "error"));
try { new PerformanceObserver(l => l.getEntries().forEach(x => { if (x.duration > 200) clog("longtask", {ms: Math.round(x.duration)}, "warn"); })).observe({entryTypes: ["longtask"]}); } catch (e) {}

/* =====================================================================
   notices — only errors, warnings and what you'd otherwise miss; errors stay until clicked; everything goes to Activity
   ===================================================================== */
function activity(text, level = "info", kind = "notice") {
  clog("activity", {text, level}, level);
  try { fetch("/api/activity", {method: "POST", headers: {"Content-Type": "application/json", "X-Hoopoe-Token": TOKEN || ""}, body: JSON.stringify({text, level, kind})}).catch(() => {}); } catch (e) {}
}
/* notice(text, {level: info|ok|warn|error, important, ms, busy, force}) */
function notice(text, o = {}) {
  const level = o.level || "info";
  if (!o.busy) activity(text, level === "ok" ? "info" : level);
  if (!o.force && !o.busy && !o.important && level !== "error" && level !== "warn") return null;
  // The same warning or note isn't shown again for ten minutes (pages reload as you move through Settings in the Mac app).
  if (!o.force && !o.busy && (level === "warn" || level === "info")) {
    try {
      const seen = JSON.parse(localStorage.getItem("hoopoe.noticesSeen") || "{}"), now = Date.now();
      if (seen[text] && now - seen[text] < 600000) return null;
      seen[text] = now;
      for (const k in seen) if (now - seen[k] > 600000) delete seen[k];
      localStorage.setItem("hoopoe.noticesSeen", JSON.stringify(seen));
    } catch (e) {}
  }
  // In the Mac app, notices are the app's: shown in its main window's corner (Settings → Appearance), not here.
  if (!o.busy && tell("notify:" + level + ":" + text)) return null;
  const sticky = level === "error" || o.ms === 0;
  const n = document.createElement("div");
  n.className = "notice" + (level !== "info" ? " " + level : "");
  n.setAttribute("role", level === "error" ? "alert" : "status");
  n.innerHTML = (o.busy ? `<span class="spin"></span>` : "") + `<span dir="auto"></span>` + (sticky && !o.busy ? `<span class="x">${icon("x", 13)}</span>` : "");
  n.children[o.busy ? 1 : 0].textContent = text;
  n.onclick = () => dismiss(n);
  $("notices").appendChild(n);
  while ($("notices").children.length > 5) $("notices").firstChild.remove();
  if (!sticky && !o.busy) n._t = setTimeout(() => dismiss(n), o.ms || (level === "warn" ? 8000 : 5000));
  return n;
}
function dismiss(n) { if (!n || !n.isConnected || n.classList.contains("out")) return; clearTimeout(n._t); n.classList.add("out"); setTimeout(() => n.remove(), 220); }
const ok = (t, important = false) => notice(t, {level: "ok", important});
const errN = t => notice(t, {level: "error"});

/* ---------- waiting: blur in; if it drags on, pulse (never fully clear); blur out when done ---------- */
const LAG_LABELS = [
  [/^PUT \/api\/workspaces\/[^/]+\/sources/, "Updating the scope's sources…"],
  [/^POST \/api\/workspaces$/, "Creating the scope…"],
  [/^POST \/api\/voices\/[^/]+\/draft/, "Drafting the voice's profile from the texts (a few minutes)…"],
  [/^POST \/api\/voices$/, "Building the voice…"],
  [/^PATCH \/api\/voices/, "Updating the voice…"],
  [/^POST \/api\/snapshot\/inspect/, "Reading the snapshot file…"],
  [/^POST \/api\/feedback/, "Saving…"],
  [/^GET \/api\/workspaces\/[^/]+\/items/, "Loading the scope's sources…"],
  [/^GET \/api\/index\/settings/, "Reading the Corpus settings…"],
  [/^GET \/api\/tags$/, "Reading your library's tags…"],
];
const NO_LAG = /^(GET \/api\/(maintenance|library\/search|creators|appearance|ui|activity|index\/status)|POST \/api\/(tags\/preview|voices\/preview|pick|activity|index\/settings|appearance|zotero\/bridge))/;
let lagCount = 0, stuckT = null;
function lagStart(label) {
  lagCount++; document.body.classList.add("lagging");
  clearTimeout(stuckT); stuckT = setTimeout(() => document.body.classList.add("stuck"), 1500);
  clog("lag.start", {label});
  if (S.modals.length && $("pal").contains(document.activeElement)) { $("pal").classList.add("working"); $("palBusy").textContent = label; }
  return notice(label, {busy: true});
}
function lagEnd(n, t0) {
  lagCount = Math.max(0, lagCount - 1);
  const secs = (performance.now() - t0) / 1000;
  if (secs > 1.5) activity(`${n.children[1].textContent.replace(/…$/, "")} took ${secs.toFixed(1)} s`, secs > 15 ? "warn" : "info", "wait");
  if (!lagCount) { clearTimeout(stuckT); document.body.classList.remove("lagging", "stuck"); $("pal").classList.remove("working"); }
  dismiss(n);
}
async function api(path, opts = {}) {
  const t0 = performance.now();
  const sig = `${opts.method || "GET"} ${path.split("?")[0]}`;
  const label = opts.quiet ? null : opts.lag || (NO_LAG.test(sig) ? null : (LAG_LABELS.find(([rx]) => rx.test(sig)) || [0, (opts.method || "GET") === "GET" ? "Loading…" : "Working…"])[1]);
  let lagN = null;
  const lagT = label ? setTimeout(() => { lagN = lagStart(label); }, 300) : null;
  let r;
  try { r = await fetch(path, {...opts, headers: {"Content-Type": "application/json", "X-Hoopoe-Token": TOKEN || "", ...(opts.headers || {})}}); }
  catch (e) { clearTimeout(lagT); if (lagN) lagEnd(lagN, t0); clog("api.fail", {path, msg: e.message}, "error"); throw new Error("Hoopoe's server isn't responding. Quit Hoopoe and open it again."); }
  clearTimeout(lagT); if (lagN) lagEnd(lagN, t0);
  const ms = Math.round(performance.now() - t0);
  if (!/status|maintenance|activity/.test(path)) clog("api", {path: path.split("?")[0], status: r.status, ms}, ms > 3000 ? "warn" : "info");
  if (!r.ok) {
    let d = await r.text(); try { d = JSON.parse(d).detail; } catch (e) {}
    if (r.status >= 500 && /^Internal Server Error/.test(String(d))) d = "Something went wrong inside Hoopoe. Details are in Help → Activity Log (With technical).";
    clog("api.error", {path, status: r.status, msg: String(d).slice(0, 200)}, "error");
    const err = new Error(d); err.status = r.status; throw err;
  }
  // Tell the Mac app something changed, so its lists refresh.
  if ((opts.method || "GET") !== "GET" && !/activity|feedback$/.test(path)) tell(sig);
  return r.json();
}

/* =====================================================================
   commands: the few actions these pages have, by name (data-cmd="…" on a button) and by key
   ===================================================================== */
const MAC = /Mac|iPhone|iPad/.test(navigator.platform);
const CMDS = [];
function cmd(id, name, ico, key, fn, opts = {}) { CMDS.push({id, name, icon: ico, key, run: fn, ...opts}); }
function hk(id) { const c = CMDS.find(c => c.id === id); return c ? c.key || "" : ""; }
function run(id) { const c = CMDS.find(c => c.id === id); if (!c || (c.when && !c.when())) return; clog("cmd", {id}); return c.run(); }
const KEYNAME = {Backquote: "`", Minus: "-", Equal: "=", BracketLeft: "[", BracketRight: "]", Backslash: "\\", Semicolon: ";", Quote: "'", Comma: ",", Period: ".", Slash: "/",
  ArrowUp: "↑", ArrowDown: "↓", ArrowLeft: "←", ArrowRight: "→", Enter: "↵", Space: "Space", Backspace: "⌫", Tab: "Tab", Escape: "Esc", Delete: "⌦"};
function comboOf(e) {
  let k = e.code;
  if (/^Key[A-Z]$/.test(k)) k = k.slice(3);
  else if (/^Digit\d$/.test(k)) k = k.slice(5);
  else if (/^F\d+$/.test(k)) {}
  else if (KEYNAME[k]) k = KEYNAME[k];
  else return null;
  return (e.ctrlKey ? "⌃" : "") + (e.altKey ? "⌥" : "") + (e.shiftKey ? "⇧" : "") + (e.metaKey ? "⌘" : "") + k;
}
function showKey(c) { return MAC ? c : c.replace("⌘", "Ctrl+").replace("⌥", "Alt+").replace("⇧", "Shift+").replace("⌃", "Ctrl+"); }
function paintKeys(root = document) {
  root.querySelectorAll("kbd[data-key]").forEach(k => { const c = hk(k.dataset.key); k.textContent = c ? showKey(c) : ""; k.style.display = c ? "" : "none"; });
}

function registerCommands() {
  // ⌘R: the sources of the voice or context on the page (or the items of the new context being made).
  cmd("sources.open", "Sources: search, add, remove, open", "books", "⌘R", () => openPalette(sourcesProvider()),
    {when: () => (S.screen === "voice" && S.voiceEdit) || (S.screen === "ctxview" && S.cxView)});
  cmd("feedback.new", "Report a problem", "flag", "", () => openFeedback());
  cmd("index.update", "Update the Corpus (OCR, items, notebooks)", "refresh", "", () => startUpdate());
  cmd("snapshot.export", "Export snapshot…", "export", "", () => exportSnap());
  cmd("snapshot.import", "Import snapshot…", "import", "", () => importSnap());
}
document.addEventListener("keydown", e => {
  if (e.isComposing || e.keyCode === 229) return;
  const c = comboOf(e); if (!c || !/[⌘⌃⌥]/.test(c)) return;   // plain keys type into fields
  const target = CMDS.find(x => hk(x.id) === c);
  if (!target || (S.modals.length && S.modals[S.modals.length - 1].id === "palOv")) return;
  e.preventDefault(); e.stopPropagation();
  run(target.id);
}, true);

/* ---------- tooltips with shortcuts ---------- */
let tipT;
document.addEventListener("mouseover", e => {
  const el = e.target.closest && e.target.closest("[data-tip]");
  clearTimeout(tipT); $("tip").style.display = "none";
  if (!el) return;
  tipT = setTimeout(() => {
    const key = el.dataset.cmd ? hk(el.dataset.cmd) : (el.dataset.tipkey || "");
    $("tip").innerHTML = esc(el.dataset.tip) + (key ? `<kbd>${esc(showKey(key))}</kbd>` : "");
    const r = el.getBoundingClientRect(), t = $("tip");
    t.style.display = "block";
    const w = t.offsetWidth;
    t.style.left = Math.max(6, Math.min(r.left + r.width / 2 - w / 2, innerWidth - w - 6)) + "px";
    t.style.top = (r.bottom + 6 + 26 > innerHeight ? r.top - 30 : r.bottom + 6) + "px";
  }, 450);
});
document.addEventListener("mousedown", () => { clearTimeout(tipT); $("tip").style.display = "none"; });
document.addEventListener("click", e => {
  const el = e.target.closest && e.target.closest("[data-cmd]");
  if (el && !el.disabled) { e.preventDefault(); e.stopPropagation(); run(el.dataset.cmd); }
});

/* =====================================================================
   modals: focus stays inside, Esc closes the top one, focus returns where it was
   ===================================================================== */
const FOCUSABLE = 'button:not([disabled]),input:not([disabled]),textarea:not([disabled]),select:not([disabled]),a[href],[tabindex]:not([tabindex="-1"])';
function openModal(id, onClose) {
  const ov = $(id);
  if (S.modals.some(m => m.id === id)) return;
  S.modals.push({id, prev: document.activeElement, onClose});
  ov.classList.add("open");
  clearTimeout(tipT); $("tip").style.display = "none";
  setTimeout(() => { const f = ov.querySelector("[autofocus]") || ov.querySelector("input,textarea"); if (f) f.focus(); }, 20);
}
/* One at a time: a second ↵ or click while a create or send is still on its way does nothing (no duplicates). The
   button named, if any, is disabled meanwhile. */
const RUNNING = new Set();
async function once(key, btnId, fn) {
  if (RUNNING.has(key)) return;
  RUNNING.add(key); const b = btnId && $(btnId), was = b && b.disabled; if (b) b.disabled = true;
  try { return await fn(); } finally { RUNNING.delete(key); if (b && b.isConnected) b.disabled = was; }
}
function closeModal(all = false) {
  do {
    const m = S.modals.pop(); if (!m) return;
    $(m.id).classList.remove("open");
    if (m.onClose) m.onClose();
    if (!all && m.prev && m.prev.isConnected) setTimeout(() => m.prev.focus(), 0);
  } while (all && S.modals.length);
  embedLeftEmpty();
}
/* When the last sheet closes over nothing (a new voice or context dismissed with Esc), the Mac app goes back to
   where you were. */
function embedLeftEmpty() {
  if (S.embedReady && !S.modals.length && S.screen === "none") tell("close");
}
function dropModal(id) {
  const i = S.modals.findIndex(m => m.id === id); if (i < 0) return;
  if (i === S.modals.length - 1) return closeModal();
  const [m] = S.modals.splice(i, 1); $(id).classList.remove("open"); if (m.onClose) m.onClose();
  const above = S.modals[i]; if (above && m.prev) above.prev = m.prev;  // focus returns to where it was before the palette
}
document.addEventListener("keydown", e => {
  if (!S.modals.length) return;
  const top = $(S.modals[S.modals.length - 1].id);
  if (e.key === "Tab") {
    const els = [...top.querySelectorAll(FOCUSABLE)].filter(x => x.offsetParent !== null);
    if (!els.length) return;
    const i = els.indexOf(document.activeElement);
    e.preventDefault();
    els[(i + (e.shiftKey ? els.length - 1 : 1) + (i < 0 && e.shiftKey ? 1 : 0)) % els.length].focus();
  } else if (e.key === "Escape" && !e.defaultPrevented) { e.preventDefault(); closeModal(); }
});
document.addEventListener("mousedown", e => { if (S.modals.length && e.target.classList && e.target.classList.contains("overlay")) closeModal(); });

/* =====================================================================
   palettes (Raycast model): type, ↑↓, ↵ primary action, other actions by their keys, ⌘K for all actions
   ===================================================================== */
const PAL = {prov: null, items: [], idx: 0, seq: 0, actIdx: 0};
function openPalette(prov) {
  PAL.prov = prov; PAL.idx = 0; PAL.sel = new Map();
  $("palIn").value = ""; $("palIn").placeholder = prov.placeholder;
  $("palScope").textContent = prov.scope || "";
  const ic = $("palIcon"); ic.outerHTML = icon(prov.icon || "search", 18).replace("<svg ", '<svg id="palIcon" ');
  $("palActs").classList.remove("open");
  openModal("palOv", () => { PAL.prov = null; if (prov.onClose) prov.onClose(); });
  palSearch();
}
async function palSearch() {
  const seq = ++PAL.seq, q = $("palIn").value;
  const items = await PAL.prov.search(q);
  if (seq !== PAL.seq || !PAL.prov) return;
  PAL.items = items; PAL.idx = Math.min(PAL.idx, Math.max(0, items.filter(i => !i.sec).length - 1));
  palRender();
}
function palRender() {
  let n = -1;
  $("palList").innerHTML = PAL.items.map(it => {
    if (it.sec) return `<div class="sec">${esc(it.sec)}</div>`;
    n++;
    const picked = it.sel && PAL.sel.has(it.sel);
    return `<div class="it ${n === PAL.idx ? "on" : ""} ${picked ? "picked" : ""}" data-n="${n}" role="option" aria-selected="${picked ? "true" : "false"}">${PAL.prov.many && it.sel ? `<span class="pk">${picked ? icon("check", 12) : ""}</span>` : ""}${typeof it.icon === "string" && it.icon.startsWith("<") ? it.icon : icon(it.icon || "command", 18)}
      <div class="tx"><div class="t" dir="auto">${it.html || esc(it.title)}</div>${it.sub ? `<div class="s" dir="auto">${esc(it.sub)}</div>` : ""}</div>
      <div class="acc">${it.acc || ""}${it.key ? `<kbd>${esc(showKey(it.key))}</kbd>` : ""}</div></div>`;
  }).join("") || `<div class="none">${esc(PAL.prov.empty ? PAL.prov.empty($("palIn").value) : "Nothing found.")}</div>`;
  palFoot();
  const on = $("palList").querySelector(".it.on"); if (on) on.scrollIntoView({block: "nearest"});
}
function palCur() { return PAL.items.filter(i => !i.sec)[PAL.idx]; }
const palMany = () => PAL.sel && PAL.sel.size && PAL.prov && PAL.prov.many ? PAL.prov.many([...PAL.sel.values()]) : null;
function palActs() { const many = palMany(); if (many) return many; const it = palCur(); return it && it.actions; }
function palFoot() {
  const acts = palActs(), a = acts && acts[0];
  $("palPrimary").innerHTML = a ? `${esc(a.label)} <kbd>↵</kbd>` : "";
  $("palPrimary").style.display = a ? "" : "none";
  $("palActBtn").style.display = acts && acts.length > 1 ? "" : "none";
  $("palHint").innerHTML = PAL.sel && PAL.sel.size ? `${PAL.sel.size} selected · <kbd>Esc</kbd> clears` : PAL.prov && PAL.prov.many ? `<kbd>⌘</kbd>-click or <kbd>⇧↑↓</kbd> to select several` : "";
}
function palToggle(it, on) { if (!it || !it.sel || !PAL.prov.many) return; if (on === undefined ? !PAL.sel.has(it.sel) : on) PAL.sel.set(it.sel, it); else PAL.sel.delete(it.sel); }
async function palDo(a) {
  if (!a) return;
  $("palActs").classList.remove("open");
  const wasMany = !!palMany();
  const keep = await a.run();
  if (wasMany) PAL.sel.clear();
  if (keep === "keep" && PAL.prov) { palSearch(); $("palIn").focus(); }
  else if (PAL.prov) dropModal("palOv");  // also when the action opened a sheet on top of the palette
}
function palActions() {
  const acts = palActs(); if (!acts) return;
  const it = {actions: acts};
  PAL.actIdx = 0;
  const box = $("palActs");
  const draw = () => { box.innerHTML = it.actions.map((a, i) => `<div class="mi ${i === PAL.actIdx ? "on" : ""}" data-a="${i}" style="padding:6px 9px;border-radius:7px;display:flex;align-items:center;gap:8px;cursor:pointer;${i === PAL.actIdx ? "background:var(--sel)" : ""}">${icon(a.icon || "command")}<span style="flex:1">${esc(a.label)}</span><kbd>${esc(a.key || (i === 0 ? "↵" : ""))}</kbd></div>`).join(""); };
  draw(); box.classList.add("open");
  box.onmousedown = e => { const d = e.target.closest("[data-a]"); if (d) { e.preventDefault(); palDo(it.actions[+d.dataset.a]); } };
  box._draw = draw; box._it = it;
}
$("palIn").addEventListener("input", () => { PAL.idx = 0; clearTimeout(PAL.t); PAL.t = setTimeout(palSearch, PAL.prov && PAL.prov.debounce || 0); });
$("palIn").addEventListener("keydown", e => {
  const acts = $("palActs");
  if (acts.classList.contains("open")) {
    const it = acts._it;
    if (e.key === "ArrowDown" || e.key === "ArrowUp") { e.preventDefault(); PAL.actIdx = (PAL.actIdx + (e.key === "ArrowDown" ? 1 : it.actions.length - 1)) % it.actions.length; acts._draw(); return; }
    if (e.key === "Enter") { e.preventDefault(); palDo(it.actions[PAL.actIdx]); return; }
    if (e.key === "Escape" || (e.metaKey && e.code === "KeyK")) { e.preventDefault(); acts.classList.remove("open"); return; }
  }
  const items = PAL.items.filter(i => !i.sec);
  if (e.key === "Escape" && PAL.sel && PAL.sel.size) { e.preventDefault(); e.stopPropagation(); PAL.sel.clear(); palRender(); return; }
  if (e.shiftKey && e.metaKey && e.code === "KeyA" && PAL.prov.many) { e.preventDefault(); items.forEach(i => palToggle(i, true)); palRender(); return; }
  if (e.key === "ArrowDown" || e.key === "ArrowUp") {
    e.preventDefault(); if (!items.length) return;
    if (e.shiftKey && PAL.prov.many) palToggle(items[PAL.idx], true);
    PAL.idx = (PAL.idx + (e.key === "ArrowDown" ? 1 : items.length - 1)) % items.length;
    if (e.shiftKey && PAL.prov.many) palToggle(items[PAL.idx], true);
    palRender(); return;
  }
  if (e.metaKey && e.code === "KeyK") { e.preventDefault(); palActions(); return; }
  if (e.key === "Enter") {
    e.preventDefault();
    const acts = palActs(); if (!acts) return;
    const c = comboOf(e);
    palDo(c === "↵" ? acts[0] : acts.find(x => x.key === c));
  }
});
// The pointer marks the row under it without redrawing the list (a redraw scrolled the list under the pointer, which
// then marked another row, and a click could land on a row that had just been replaced). Moving the pointer counts;
// the list scrolling under a still pointer doesn't.
$("palList").addEventListener("mousemove", e => {
  if (e.movementX === 0 && e.movementY === 0) return;
  const d = e.target.closest(".it"); if (!d || +d.dataset.n === PAL.idx) return;
  const was = $("palList").querySelector(".it.on"); if (was) was.classList.remove("on");
  d.classList.add("on"); PAL.idx = +d.dataset.n; palFoot();
});
$("palList").addEventListener("click", e => {
  const d = e.target.closest(".it"); if (!d) return;
  PAL.idx = +d.dataset.n; const it = palCur();
  if ((e.metaKey || e.ctrlKey || e.target.closest(".pk")) && PAL.prov.many && it && it.sel) { palToggle(it); palRender(); $("palIn").focus(); return; }
  const acts = palActs(); palDo(acts && acts[0]);
});
$("palPrimary").onclick = () => { const acts = palActs(); palDo(acts && acts[0]); };
$("palActBtn").onclick = () => palActions();

const CHECK = () => `<span class="inws">${icon("check", 15)}</span>`;

/* ---------- sources palette: search with /author: /year: /title: /context: /type:, pick several, act on all.
   Its target is the voice on the page or the context on the page. ---------- */
const FILTER_HINT = "/author: /year: /title: /scope: /type:";
function sourcesProvider() {
  const W = S.wss.find(w => w.id === S.cxView);
  const mode = S.screen === "voice" && S.voiceEdit ? "voice" : "context";
  const target = () => ({voice: S.voiceEdit && `the voice ${S.voiceEdit.name}`, context: W && `“${W.title}”`}[mode]);
  const members = () => mode === "voice" ? new Set((S.voiceEdit.works || []).map(w => w.key))
    : mode === "context" && S.items[W.id] ? new Set(S.items[W.id].items.map(x => x.key)) : new Set();
  const change = async (keys, add) => {
    if (!keys.length) return;
    if (mode === "voice") { for (const k of keys) await voiceWork(k, add); }
    else await wsSources(add ? {add: keys} : {remove: keys}, W.id);
  };
  const itemOf = it => {
    const inside = members().has(it.key), acts = [];
    acts.push({label: inside ? `Remove from ${target()}` : `Add to ${target()}`, icon: inside ? "minus" : "plus", run: async () => { await change([it.key], !inside); return "keep"; }});
    acts.push({label: "Open the PDF", icon: "pdf", key: "⌘↵", run: () => openPdf(it.key)});
    acts.push({label: "Show in Library", icon: "reveal", key: "⇧↵", run: () => { location.href = `zotero://select/library/items/${it.key}`; }});
    return {icon: "books", title: `${it.authors || "—"} (${it.year || "n.d."}) ${it.title}`, sel: it.key,
      sub: it.via === "tag" ? `via a library tag${(it.tags || []).length ? ": " + it.tags.join(", ") : ""}` : it.type || "",
      acc: inside ? CHECK() : "", actions: acts};
  };
  return {
    placeholder: `Search your library · ${FILTER_HINT}` + (mode === "context" ? " · # for library tags" : ""),
    icon: "books", debounce: 220, scope: `→ ${target()}`,
    async search(q) {
      q = q.trim();
      if (mode === "context") await ctxItems(W.id);
      if (q.startsWith("#")) {
        if (mode !== "context") return [{sec: "Library tags can only be added to a scope"}];
        if (!S.tags) { try { S.tags = (await api("/api/tags")).tags; } catch (e) { S.tags = []; } }
        const t = q.slice(1).toLowerCase(), curT = S.items[W.id].rule.tags || [];
        const list = (S.tags || []).filter(x => x.tag.toLowerCase().includes(t)).slice(0, 40);
        if (/[*?]/.test(t)) list.unshift({tag: q.slice(1), numItems: "pattern"});
        return [{sec: `Library tags in ${target()}`}, ...list.map(x => {
          const on = curT.includes(x.tag);
          return {icon: "tag", title: x.tag, acc: (on ? CHECK() : "") + `<span>${esc(x.numItems ?? "")}</span>`,
            actions: [{label: on ? "Remove the tag" : "Add the tag", icon: on ? "minus" : "plus",
              run: async () => { await wsSources({tags: on ? curT.filter(y => y !== x.tag) : [...curT, x.tag]}, W.id); return "keep"; }}]};
        })];
      }
      if (!q) {
        const out = [];
        const now = mode === "voice" ? S.voiceEdit.works : mode === "context" && S.items[W.id] ? S.items[W.id].items : [];
        if (now.length) out.push({sec: `In ${target()} (${now.length})`}, ...now.slice(0, 300).map(itemOf));
        return out;
      }
      try {
        const res = await api(`/api/library/search?q=${encodeURIComponent(q)}`);
        return res.length ? [{sec: "Your library"}, ...res.map(itemOf)] : [];
      } catch (e) { return [{sec: e.message}]; }
    },
    many: items => {
      const keys = items.map(i => i.sel), mem = members(), add = keys.filter(k => !mem.has(k)), rem = keys.filter(k => mem.has(k));
      const n = k => `${k.length} source${k.length > 1 ? "s" : ""}`;
      const remA = rem.length ? {label: `Remove ${n(rem)} from ${target()}`, icon: "minus", run: async () => { await change(rem, false); return "keep"; }} : null;
      const addA = add.length ? {label: `Add ${n(add)} to ${target()}`, icon: "plus", run: async () => { await change(add, true); return "keep"; }} : null;
      const both = (rem.length >= add.length ? [remA, addA] : [addA, remA]).filter(Boolean);
      if (both[1]) both[1].key = "⌥↵";
      return both;
    },
    empty: q => q ? `No items match “${q}”.` : `Type to search your library. Narrow it with ${FILTER_HINT}, e.g. “/author: guattari /year: 1980”.`,
  };
}
async function openPdf(key) {
  try { const d = await api(`/api/items/${key}/open`, {quiet: true}); location.href = d.zotero; if (!d.kind) notice("This item has no PDF or EPUB on this Mac; showing it in your library.", {level: "warn"}); }
  catch (e) { errN(e.message); }
}

/* =====================================================================
   appearance
   ===================================================================== */
function applyAccent(hex) {
  S.accent = hex;
  const n = parseInt(hex.slice(1), 16), lum = (0.299 * (n >> 16) + 0.587 * ((n >> 8) & 255) + 0.114 * (n & 255)) / 255;
  document.documentElement.style.setProperty("--accent", hex);
  document.documentElement.style.setProperty("--on-accent", lum > 0.66 ? "#1d1d1f" : "#ffffff");
  // an earth accent's dark shade: a rule of its own, for dark mode (system or chosen)
  let st = document.getElementById("accentDark");
  if (!st) { st = document.createElement("style"); st.id = "accentDark"; document.head.appendChild(st); }
  const d = EARTH_DARK[hex.toLowerCase()];
  st.textContent = d ? `@media (prefers-color-scheme:dark){:root:not([data-theme="light"]){--accent:${d}!important}} :root[data-theme="dark"]{--accent:${d}!important}` : "";
  renderSwatches();
}
/* the citations' color: the accent, or a color of their own */
function applyCiteColor(c) {
  S.citeColor = c || "accent";
  if (S.citeColor === "accent") document.documentElement.style.removeProperty("--cite");
  else document.documentElement.style.setProperty("--cite", S.citeColor);
  renderSwatches();
}
async function setCiteColor(c) {
  applyCiteColor(c);
  try { await api("/api/appearance", {method: "POST", body: JSON.stringify({cite_color: c}), quiet: true}); } catch (e) { errN(e.message); }
}
function renderSwatches() {
  const cc = S.citeColor || "accent";
  if ($("citeSwatches")) $("citeSwatches").innerHTML = `<button class="sw ${cc === "accent" ? "on" : ""}" data-tip="Match the accent" aria-label="Match the accent" style="background:conic-gradient(var(--accent) 0 50%, transparent 0) , var(--hover)" onclick="setCiteColor('accent')"></button>` +
    ACCENTS.map(([n, h]) => `<button class="sw ${h === cc ? "on" : ""}" data-tip="${n}" aria-label="${n}" style="background:${h}" onclick="setCiteColor('${h}')"></button>`).join("") +
    `<label class="chk" style="margin-left:6px">Custom <input type="color" value="${cc === "accent" ? S.accent : cc}" onchange="setCiteColor(this.value)" style="width:28px;height:24px;border:0;background:none;padding:0"></label>`;
  $("swatches").innerHTML = ACCENTS.map(([n, h]) => `<button class="sw ${h === S.accent ? "on" : ""}" data-tip="${n}" aria-label="${n}" style="background:${h}" onclick="setAccent('${h}')"></button>`).join("") +
    `<label class="chk" style="margin-left:6px">Custom <input type="color" value="${S.accent}" onchange="setAccent(this.value)" style="width:28px;height:24px;border:0;background:none;padding:0"></label>`;
}
const FONTS = {system: '-apple-system, BlinkMacSystemFont, "Segoe UI", system-ui, sans-serif', serif: '"New York", "Iowan Old Style", Georgia, serif',
  rounded: 'ui-rounded, "SF Pro Rounded", -apple-system, system-ui, sans-serif', mono: 'ui-monospace, "SF Mono", Menlo, monospace'};
function applyTheme(t) {
  if (t === "light" || t === "dark") document.documentElement.dataset.theme = t; else delete document.documentElement.dataset.theme;
  document.querySelectorAll('#themeSeg button').forEach(b => b.setAttribute("aria-checked", String(b.dataset.v === (t || "system"))));
  S.theme = t || "system";
}
$("themeSeg").addEventListener("click", async e => {
  const b = e.target.closest("button"); if (!b) return;
  applyTheme(b.dataset.v);
  try { await api("/api/appearance", {method: "POST", body: JSON.stringify({theme: b.dataset.v}), quiet: true}); } catch (x) { errN(x.message); }
});
// ←→ move through the theme buttons, as in a segmented control
$("themeSeg").addEventListener("keydown", e => {
  if (e.key !== "ArrowLeft" && e.key !== "ArrowRight") return;
  const bs = [...$("themeSeg").querySelectorAll("button")], i = bs.indexOf(document.activeElement), j = Math.max(0, Math.min(bs.length - 1, i + (e.key === "ArrowRight" ? 1 : -1)));
  bs[j].focus(); bs[j].click(); e.preventDefault();
});
/* interface font (these pages use it too); the transcript's font, text size and width are the Mac app's to apply */
function applyFont(f, size, resp, margins) {
  S.font = f || "system"; S.fontSize = size || "medium"; S.respFont = resp || "newyork"; S.margins = margins || "medium";
  document.body.style.fontFamily = FONTS[S.font] || FONTS.system;
  $("prefFont").value = S.font; $("prefRespFont").value = S.respFont; $("prefSize").value = S.fontSize; $("prefMargins").value = S.margins;
}
async function setFont(change) {
  applyFont(change.font ?? S.font, change.font_size ?? S.fontSize, change.response_font ?? S.respFont, change.margins ?? S.margins);
  try { await api("/api/appearance", {method: "POST", body: JSON.stringify(change), quiet: true}); tell("appearance"); } catch (e) { errN(e.message); }
}
$("prefFont").addEventListener("change", e => setFont({font: e.target.value}));
$("prefRespFont").addEventListener("change", e => setFont({response_font: e.target.value}));
// The conversation's fonts (the Mac app draws them): questions, answers, comments; and how long an answer to a
// comment may be.
for (const [id, key] of [["prefQFont", "question_font"], ["prefEliFont", "eli_font"]])
  $(id).addEventListener("change", async e => {
    try { await api("/api/appearance", {method: "POST", body: JSON.stringify({[key]: e.target.value}), quiet: true}); tell("appearance"); } catch (x) { errN(x.message); }
  });
$("prefSize").addEventListener("change", e => setFont({font_size: e.target.value}));
$("prefMargins").addEventListener("change", e => setFont({margins: e.target.value}));
// Between the conversation's lines (the Mac app draws them): compact, medium, airy (0.44.16).
$("prefSpacing").addEventListener("change", async e => {
  try { await api("/api/appearance", {method: "POST", body: JSON.stringify({line_spacing: e.target.value}), quiet: true}); tell("appearance"); } catch (x) { errN(x.message); }
});
/* the app icon: the hoopoe's head (the default) or its crest alone (the Mac app sets its Dock icon from this) */
const ICON_STYLES = [["ink", "Ink"], ["tips", "Tips"], ["wash", "Wash"], ["seal", "Seal"], ["dark", "Dark"]];
function renderIconChoices() {
  const c = S.iconStyle || "tips";
  $("iconStyles").innerHTML = ICON_STYLES.map(([k, n]) => `<button class="${k === c ? "on" : ""}" aria-label="${n}" aria-pressed="${k === c}" onclick="setIcon({icon_style:'${k}'})"><img class="appicon" src="/static/icons/hoopoe-${k}.svg?v=${window.V || ""}" alt="">${n}</button>`).join("");
}
async function setIcon(change) {
  if (change.icon_style) S.iconStyle = change.icon_style;
  renderIconChoices();
  try { await api("/api/appearance", {method: "POST", body: JSON.stringify(change), quiet: true}); tell("appearance"); } catch (e) { errN(e.message); }
}
/* Theme: the surfaces, and its own accent with it */
function applyPalette(p) { if (p && p !== "grey") document.documentElement.dataset.palette = p; else delete document.documentElement.dataset.palette; }
$("prefPalette").addEventListener("change", async e => {
  const p = e.target.value; applyPalette(p); applyAccent(THEME_ACCENT[p]);
  try { await api("/api/appearance", {method: "POST", body: JSON.stringify({palette: p, accent: THEME_ACCENT[p]}), quiet: true}); tell("appearance"); } catch (x) { errN(x.message); }
});
$("prefUsageFrom").addEventListener("change", async e => {
  try { await api("/api/appearance", {method: "POST", body: JSON.stringify({usage_from: +e.target.value}), quiet: true}); tell("appearance"); } catch (x) { errN(x.message); }
});
$("prefCiteStyle").addEventListener("change", async e => {
  try { await api("/api/appearance", {method: "POST", body: JSON.stringify({cite_style: e.target.value}), quiet: true}); tell("appearance"); } catch (x) { errN(x.message); }
});
$("prefNotices").addEventListener("change", async e => {
  try { await api("/api/appearance", {method: "POST", body: JSON.stringify({notice_position: e.target.value}), quiet: true}); tell("appearance"); }
  catch (x) { errN(x.message); }
});
async function setAccent(h) { applyAccent(h); try { await api("/api/appearance", {method: "POST", body: JSON.stringify({accent: h}), quiet: true}); } catch (e) { errN(e.message); } }
/* =====================================================================
   dates and durations
   ===================================================================== */
function fmtTime(ts) {
  const d = new Date(ts * 1000), now = new Date();
  if (d.toDateString() === now.toDateString()) return d.toLocaleTimeString([], {hour: "numeric", minute: "2-digit"});
  const y = new Date(now); y.setDate(now.getDate() - 1);
  if (d.toDateString() === y.toDateString()) return "Yesterday";
  return d.toLocaleDateString([], {day: "numeric", month: "short"});
}
const fmtFull = ts => new Date(ts * 1000).toLocaleString([], {day: "numeric", month: "short", hour: "numeric", minute: "2-digit"});
/* An index version ("20261116-163332-studio-mac": made at 16:33:32 UTC on studio-mac) as people read it:
   when it was made, here, e.g. "Nov 16, 8:03 PM". The full id is in its tooltip. */
const shortVer = id => {
  const m = /^(\d{4})(\d\d)(\d\d)-(\d\d)(\d\d)(\d\d)/.exec(id || "");
  if (!m) return id || "";
  const d = new Date(Date.UTC(+m[1], m[2] - 1, +m[3], +m[4], +m[5], +m[6]));
  const sameYear = d.getFullYear() === new Date().getFullYear();
  return d.toLocaleString([], {month: "short", day: "numeric", ...(sameYear ? {} : {year: "numeric"}), hour: "numeric", minute: "2-digit"});
};
const verTag = id => `<span title="${esc(id)}">${esc(shortVer(id))}</span>`;
const num = n => n == null ? "?" : Number(n).toLocaleString("en-US");   // 47,213
// The same form as the app's status bar: "45 s", "12 min", "2 h 5 min".
const fmtDur = s => s < 90 ? Math.round(s) + " s" : s < 5400 ? Math.round(s / 60) + " min" : `${Math.floor(s / 3600)} h ${Math.round((s % 3600) / 60)} min`;

/* =====================================================================
   contexts
   ===================================================================== */
async function loadContexts() { try { S.wss = await api("/api/contexts", {quiet: true}); } catch (e) {} }
async function ctxItems(wid, force) {
  if (force || !S.items[wid]) { try { S.items[wid] = await api(`/api/contexts/${wid}/items`, {quiet: true}); } catch (e) { S.items[wid] = null; } }
  return S.items[wid];
}

 
/* a context: its Zotero tags, sources, conversations and memory. Renaming and deleting it are on its tile in the Mac
   app (Configure → Contexts); ⌘R or the button here edits its sources. */
/* ---------- a context: four sources (Library, Vault, Web, Folder), a row each (0.44.29, bctx.html's 1): Everything,
   Some of it, or Off (a folder: Off or the folder chosen). "Some of it" adds tags, collections, items, folders or sites
   from a list as chips; a chip's sign says how it counts: + takes in only such things, − leaves them out (click the
   sign to flip it). On with no chips: all of it. An existing context saves as you change it; a new one with Save (or
   Save and Use, when it was opened from the New conversation sheet, which then gets it). ---------- */
const CX_SRC = [["library", "Library", "library"], ["vault", "Notebooks", "vault"], ["web", "Websites", "globe"], ["folder", "Folder", "folder"]];
const CX_HINT = {library: "Add a tag or an item…", vault: "Add a notebook or a folder…", web: "Add a site…", folder: "Narrow to a subfolder or a kind of file…"};
async function openCtxView(wid) {
  S.cxView = wid; showView("ctxView");
  let d;
  if (wid === "new") d = {id: "new", title: "", sources: {library: {on: true, rules: []}, vault: {on: false, rules: []}, web: {on: false, rules: []}, folder: {on: false, rules: [], path: ""}}};
  else { try { d = await api(`/api/contexts/${wid}`); } catch (e) { $("cxTitle").textContent = "This scope is gone"; $("cxBody").innerHTML = ""; return; } }
  S.cx = d;
  $("cxTitle").textContent = d.title || "New scope";
  const back = new URLSearchParams(location.search).get("return");
  $("cxBody").innerHTML = `<input class="cxname" id="cxName" placeholder="Name the scope" value="${esc(d.title)}" spellcheck="false"><div id="cxSrcs"></div><div class="cxsum" id="cxSum"></div>
    ${wid === "new" ? `<div class="cxfoot"><button class="btn" onclick="cxCancel()">Cancel</button><button class="btn primary" id="cxSave" onclick="cxSave()">${back ? "Create and Use" : "Create"}</button></div>` : ""}
    ${wid === "new" ? "" : `<div id="cxConvs"></div>`}`;
  $("cxName").addEventListener("input", () => cxChanged());
  cxDraw(); await cxConvs();
  if (wid === "new") $("cxName").focus();
}
/* The conversations that use the scope on screen; read again when the app's list changes (it calls this) and when the
   window comes back to the front. */
async function cxConvs() {
  const wid = S.cxView, box = $("cxConvs");
  if (!box || !wid || wid === "new") return;
  let all; try { all = await api("/api/conversations", {quiet: true}); } catch (e) { return; }
  if (S.cxView !== wid) return;
  const convs = all.filter(c => !c.deleted && (c.context || []).some(a => a.type === "context" && a.id === wid));
  box.innerHTML = !convs.length ? "" : `<div class="cfgrow"><label>Conversations</label><div>${convs.map(c => `<div class="row-i conv" role="button" tabindex="0" onclick="tell('nav:conversation:${c.id}')"><span class="t">${esc(c.title)}</span><span class="n">${esc(fmtTime(c.last || c.created))}</span></div>`).join("")}</div></div>`;
}
window.addEventListener("focus", () => cxConvs());
/* The sources (0.44.55, scope1x.html's 2): a row each, its icon (click: use it or leave it out) and a field. An empty
   field is all of it ("Library: all"); what's typed narrows it: a tag or item, a notebook or folder, a site, as a
   token. Click a token to switch it between taken in and left out (struck through); ✕ removes it; a leading − leaves
   out. The folder: a button that asks for it, then the path. */
const CX_PH = {library: "Library: all", vault: "Notebooks: all", web: "Websites: any site", folder: "Narrow to a subfolder or kind of file"};
function cxOnOff(k) {
  const s = S.cx.sources[k];
  if (k === "folder" && !s.on && !s.path) { cxPickFolder(); return; }
  s.on = !s.on; cxDraw(); cxChanged();
}
function cxDraw() {
  const d = S.cx;
  $("cxSrcs").innerHTML = CX_SRC.map(([k, n, ic]) => {
    const s = d.sources[k];
    const chips = s.rules.map((r, i) => `<span class="cxchip ${r[0] === "+" ? "" : "out"}"><button class="sg" onclick="cxFlip('${k}',${i})" title="${r[0] === "+" ? "Leave it out" : "Take it in"}">${r[1] === "item" ? `<span class="kd">item</span>` : ""}${esc(r[3] || r[2])}</button><button class="x" onclick="cxDrop('${k}',${i})" title="Remove" aria-label="Remove">✕</button></span>`).join("");
    const btn = `<button class="cxib" onclick="cxOnOff('${k}')" title="${s.on ? "Leave out " : "Use "}${n}" aria-label="${n}" aria-pressed="${s.on}">${icon(ic, 16)}</button><span class="cxlb">${n}</span>`;
    if (k === "folder") {
      return `<div class="cxrow2 ${s.on ? "" : "off"}" data-k="folder">${btn}<div class="cxfolder">${s.on && s.path
        ? `<span class="cxchip path"><button class="sg" onclick="cxPickFolder()" title="Change…">${esc(s.path)}</button><button class="x" onclick="S.cx.sources.folder.on=false;cxDraw();cxChanged()" title="Remove" aria-label="Remove">✕</button></span>
           <span class="cxfield inline">${chips}<span class="cxadd"><input data-k="folder" spellcheck="false" placeholder="${s.rules.length ? "" : CX_PH.folder}"><span class="cxac" id="cxac-folder" hidden></span></span></span>`
        : `<button class="btn" onclick="cxPickFolder()">Choose…</button>`}</div></div>`;
    }
    return `<div class="cxrow2 ${s.on ? "" : "off"}" data-k="${k}">${btn}<div class="cxfield" onclick="if(!event.target.closest('button'))cxFocus('${k}')">${chips}
      <span class="cxadd"><input data-k="${k}" spellcheck="false" autocomplete="off" placeholder="${s.rules.length ? "" : CX_PH[k]}" ${s.on ? "" : "disabled"}><span class="cxac" id="cxac-${k}" hidden></span></span></div></div>`;
  }).join("");
  document.querySelectorAll("#cxSrcs .cxadd input").forEach(inp => {
    inp.addEventListener("input", () => cxSuggest(inp));
    inp.addEventListener("keydown", e => cxKey(e, inp));
    inp.addEventListener("blur", () => setTimeout(() => { const b = $("cxac-" + inp.dataset.k); if (b) b.hidden = true; }, 150));
  });
  iconize($("cxSrcs"));
  cxSum();
}
/* ---------- New Conversation (0.44.55): name, voice and scope in one sheet. The scope: a saved one, or sources set
   here (the same rows as a scope's page); folded, one line says what it draws on. Start: a saved scope unchanged is
   used as it is; sources changed are saved as a scope (named as asked, or after the conversation); the library alone,
   as at first, needs none. The app makes the conversation (newconv:{json}). ---------- */
const NC_DEFAULT = () => ({library: {on: true, rules: []}, vault: {on: false, rules: []}, web: {on: false, rules: []}, folder: {on: false, rules: [], path: ""}});
async function openNewConv(voice, context) {
  showView("ncView");
  document.body.classList.add("ncpage");
  S.cx = {id: "new", title: "", sources: NC_DEFAULT()}; S.nc = {saved: "", touched: false};
  let voices = [], scopes = [];
  try { [voices, scopes] = await Promise.all([api("/api/voices", {quiet: true}), api("/api/contexts", {quiet: true})]); } catch (e) {}
  $("ncVoice").innerHTML = `<option value="">Neutral</option>` + voices.map(v => `<option value="${esc(v.id)}" ${v.id === voice ? "selected" : ""}>${esc(v.name)}</option>`).join("");
  $("ncSaved").innerHTML = `<option value="">Custom</option>` + scopes.map(w => `<option value="${esc(w.id)}">${esc(w.title)}</option>`).join("");
  $("ncSaved").onchange = () => ncUse($("ncSaved").value);
  $("ncFold").onclick = () => ncFold(!$("ncEdit").hidden ? false : true);
  $("ncSave").onchange = () => { $("ncSaveName").disabled = !$("ncSave").checked; if ($("ncSave").checked) { $("ncSaveName").value ||= $("ncName").value; $("ncSaveName").focus(); } };
  $("ncCancel").onclick = () => tell("close");
  $("ncStart").onclick = ncStart;
  $("ncName").addEventListener("keydown", e => { if (e.key === "Enter" && !e.isComposing) { e.preventDefault(); ncStart(); } });
  document.addEventListener("keydown", e => {
    if (!document.body.classList.contains("ncpage")) return;
    if (e.key === "Escape" && ![...document.querySelectorAll(".cxac")].some(b => !b.hidden)) { e.preventDefault(); tell("close"); }
  });
  if (context && scopes.some(w => w.id === context)) { $("ncSaved").value = context; await ncUse(context); } else cxDraw();
  new ResizeObserver(() => tell("height:" + Math.ceil($("ncView").getBoundingClientRect().height + 28))).observe($("ncView"));
  $("ncName").focus();
}
async function ncUse(id) {
  S.nc.saved = id; S.nc.touched = false;
  if (id) { try { S.cx.sources = (await api(`/api/contexts/${id}`, {quiet: true})).sources; } catch (e) {} }
  else S.cx.sources = NC_DEFAULT();
  cxDraw();
}
function ncFold(open) { $("ncEdit").hidden = !open; $("ncFold").setAttribute("aria-expanded", open); $("ncScope").classList.toggle("open", open); }
async function ncStart() {
  const name = $("ncName").value.trim(), voice = $("ncVoice").value, src = S.cx.sources;
  const plain = JSON.stringify(src) === JSON.stringify(NC_DEFAULT());
  let context = S.nc.saved && !S.nc.touched ? S.nc.saved : "";
  if (!context && ($("ncSave").checked || !plain)) {
    const title = ($("ncSave").checked && $("ncSaveName").value.trim()) || name || "Untitled scope";
    try { context = (await api("/api/contexts", {method: "POST", body: JSON.stringify({title, sources: src})})).id; tell("contexts"); }
    catch (e) { errN(e.message); return; }
  }
  tell("newconv:" + JSON.stringify({name, voice, context}));
}

/* What a conversation in this context searches, in words; the library's part counted (POST /api/contexts/size). */
let cxSizeT;
/* What a scope draws on, as one plain phrase (raw text: escape it where it's shown): the New Scope sentence and the
   closed card's line say it the same way (0.44.44). */
function cxPhrase(src, z) {
  const part = k => {
    const x = src[k]; if (!x || !x.on) return "";
    const r = x.rules, plus = r.filter(y => y[0] === "+").map(y => y[3] || y[2]), minus = r.filter(y => y[0] !== "+").map(y => y[3] || y[2]);
    const not = minus.length ? ` but not ${minus.join(", ")}` : "";
    if (k === "library") {
      const size = z && z.key === JSON.stringify(src) ? (z.whole ? "" : ` (${num(z.items)} item${z.items === 1 ? "" : "s"})`) : "";
      return (plus.length ? `${plus.join(", ")} in your library` : "all your library") + not + size;
    }
    if (k === "vault") return (plus.length ? `your notebooks ${plus.join(", ")}` : "all your notebooks") + not;
    if (k === "web") return (plus.length ? plus.join(", ") : "any website") + not;
    return x.path ? `the folder ${x.path.split("/").pop()}${plus.length ? ` (${plus.join(", ")})` : ""}${not}` : "a folder, once you choose it";
  };
  const parts = CX_SRC.map(([k]) => part(k)).filter(Boolean);
  return parts.length > 1 ? parts.slice(0, -1).join("; ") + " and " + parts[parts.length - 1] : parts[0] || "";
}
function cxSum() {
  // One plain sentence (0.44.41: "Library everything" on the left, "all your library" on the right)
  const d = S.cx, z = S.cxSize, and = cxPhrase(d.sources, z);
  $("cxSum").innerHTML = `<span class="tx">${and ? `Draws on ${esc(and)}.` : "Draws on nothing: answers come from the AI model alone."}</span>`;
  clearTimeout(cxSizeT);
  const key = JSON.stringify(d.sources);
  if (!d.sources.library.on || (z && z.key === key)) return;
  cxSizeT = setTimeout(async () => {
    try {
      const r = await api("/api/contexts/size", {method: "POST", body: JSON.stringify({sources: d.sources}), quiet: true});
      S.cxSize = {...r, key}; if (S.cx === d) cxSum();
    } catch (e) {}
  }, 300);
}
function cxFlip(k, i) { const r = S.cx.sources[k].rules[i]; r[0] = r[0] === "+" ? "-" : "+"; cxDraw(); cxChanged(); }
function cxDrop(k, i) { S.cx.sources[k].rules.splice(i, 1); cxDraw(); cxChanged(); }
async function cxPickFolder() {
  try { const p = await pickPath("folder", "Folder (full path):"); if (p) { S.cx.sources.folder.path = p.replace(/\/$/, ""); S.cx.sources.folder.on = true; cxDraw(); cxChanged(); } }
  catch (e) { errN(e.message); }
}
let cxAC = {k: null, i: 0, list: []}, cxT;
async function cxSuggest(inp) {
  const k = inp.dataset.k, box = $("cxac-" + k), q = inp.value.replace(/^[+\-−]/, "");
  clearTimeout(cxT);
  cxT = setTimeout(async () => {
    let list = [];
    try { list = await api(`/api/contexts-suggest?source=${k}&q=${encodeURIComponent(q)}&path=${encodeURIComponent(S.cx.sources.folder.path || "")}`, {quiet: true}); } catch (e) {}
    const have = new Set(S.cx.sources[k].rules.map(r => r[1] + "|" + r[2]));
    list = list.filter(o => !have.has(o.kind + "|" + o.value)).slice(0, 12);
    cxAC = {k, i: 0, list};
    if (!q) { box.hidden = true; return; }   // suggestions while typing
    box.innerHTML = list.map((o, i) => `<div class="o ${i ? "" : "hi"}" onmousedown="event.preventDefault();cxPick(${i})"><span class="k">${esc(o.kind)}</span><span class="v">${esc(o.label)}${o.title ? ` <span class="muted">${esc(o.title)}</span>` : ""}</span><span class="c">${esc(String(o.count || ""))}</span></div>`).join("") || `<div class="hd">Nothing matches.</div>`;
    box.hidden = !box.innerHTML;
  }, 120);
}
function cxKey(e, inp) {
  const k = inp.dataset.k, box = $("cxac-" + k);
  if (e.key === "Backspace" && !inp.value && S.cx.sources[k].rules.length) { S.cx.sources[k].rules.pop(); cxDraw(); cxChanged(); cxFocus(k); return; }
  if (e.key === "Tab" && !box.hidden && cxAC.list.length && inp.value) { e.preventDefault(); cxPick(cxAC.i); return; }
  if (box.hidden) return;
  if (e.key === "ArrowDown" || e.key === "ArrowUp") { e.preventDefault(); if (!cxAC.list.length) return; cxAC.i = (cxAC.i + (e.key === "ArrowDown" ? 1 : cxAC.list.length - 1)) % cxAC.list.length; box.querySelectorAll(".o").forEach((o, i) => o.classList.toggle("hi", i === cxAC.i)); }
  else if (e.key === "Enter") { e.preventDefault(); cxPick(cxAC.i); }
  else if (e.key === "Escape") { e.preventDefault(); e.stopPropagation(); inp.value = ""; box.hidden = true; }
}
/* A pick goes in taken in (+); a typed − first leaves it out instead. */
function cxPick(i) {
  const o = cxAC.list[i]; if (!o) return;
  const inp = document.querySelector(`.cxadd input[data-k="${cxAC.k}"]`), sign = inp && /^[\-−]/.test(inp.value) ? "-" : "+";
  S.cx.sources[cxAC.k].rules.push([sign, o.kind, o.value, o.label, o.title || ""]);
  const k = cxAC.k; cxDraw(); cxChanged(); cxFocus(k);
}
function cxFocus(k) { const i = document.querySelector(`.cxadd input[data-k="${k}"]`); if (i) i.focus(); }
let cxSaveT = null;
function cxChanged() {
  if (S.nc && document.body.classList.contains("ncpage") && S.nc.saved && !S.nc.touched) { S.nc.touched = true; $("ncSaved").value = ""; }
  if (S.cx.id === "new") return;   // a new context: Save
  clearTimeout(cxSaveT); cxSaveT = setTimeout(cxFlush, 500);
}
/* Save the scope now: after a pause in changing it, or as its card closes. */
async function cxFlush() {
  clearTimeout(cxSaveT); cxSaveT = null;
  const id = S.cx.id, body = {title: $("cxName").value.trim() || S.cx.title, sources: S.cx.sources};
  try {
    const d = await api(`/api/contexts/${id}`, {method: "PUT", body: JSON.stringify(body), quiet: true});
    if (S.cx.id === id && !cxSaveT) S.cx = {...S.cx, ...d};
    tell("contexts");   // the app's lists and title bar read it again
  } catch (e) { errN(e.message); }
}
async function cxSave() {
  const title = $("cxName").value.trim();
  if (!title) { $("cxName").focus(); errN("Give the scope a name."); return; }
  try {
    const d = await api("/api/contexts", {method: "POST", body: JSON.stringify({title, sources: S.cx.sources})});
    tell("contextSaved:" + d.id);   // the New conversation sheet takes it; the app's lists read it again
    if (!new URLSearchParams(location.search).get("return")) tell(`nav:context:${d.id}`);   // the app shows its page, in the form's place
  } catch (e) { errN(e.message); }
}
function cxCancel() { tell("close"); }

async function wsSources(change, wid) {
  const w = S.wss.find(x => x.id === wid); if (!w) return;
  const before = (S.items[wid] && S.items[wid].rule.tags || []).length;
  try {
    const r = await api(`/api/contexts/${wid}/sources`, {method: "PUT", body: JSON.stringify(change)});
    const what = change.tags ? (change.tags.length > before ? `Library tag “${change.tags[change.tags.length - 1]}” added` : "Library tag removed") : change.add ? (change.add.length > 1 ? `${change.add.length} sources added` : "Source added") : (change.remove.length > 1 ? `${change.remove.length} sources removed` : "Source removed");
    ok(`${what}. “${w.title}” now has ${r.n_items} source${r.n_items === 1 ? "" : "s"}.`);
    if (r.flagged) notice(`${r.flagged} memory entr${r.flagged === 1 ? "y cites" : "ies cite"} a removed source and ${r.flagged === 1 ? "is" : "are"} flagged for review.`, {level: "warn"});
    await loadContexts(); await ctxItems(wid, true);
    if (S.screen === "ctxview" && S.cxView === wid) openCtxView(wid);
  } catch (e) { errN(e.message); }
}

/* =====================================================================
   autocomplete with chips (tags, authors)
   ===================================================================== */
function makeAC(container, o) {
  container.innerHTML = `<div class="acbox"><span class="chips" style="display:contents"></span><input placeholder="${esc(o.placeholder)}" autocomplete="off" spellcheck="false" aria-autocomplete="list"></div><div class="acl" role="listbox"></div>`;
  const box = container.querySelector(".acbox"), inp = box.querySelector("input"), list = container.querySelector(".acl"), chipsEl = box.querySelector(".chips");
  let items = [], idx = -1, seq = 0, t;
  box.onclick = () => inp.focus();
  const drawChips = () => { chipsEl.innerHTML = o.chips().map((c, i) => `<span class="tagchip" dir="auto">${icon(o.chipIcon || "tag", 12)}${esc(c)}<button tabindex="-1" data-x="${i}" aria-label="Remove">${icon("x", 11)}</button></span>`).join(""); };
  chipsEl.onclick = e => { const b = e.target.closest("[data-x]"); if (b) { e.stopPropagation(); o.remove(+b.dataset.x); drawChips(); } };
  const draw = () => {
    list.innerHTML = items.map((it, i) => `<div class="${i === idx ? "on" : ""}" data-i="${i}" role="option"><span dir="auto">${esc(it.label)}</span><span class="muted">${esc(it.sub ?? "")}</span></div>`).join("");
    list.classList.toggle("open", items.length > 0);
    const on = list.querySelector(".on"); if (on) on.scrollIntoView({block: "nearest"});
  };
  const pick = it => { if (!it) return; o.add(it.value); inp.value = ""; items = []; draw(); drawChips(); };
  inp.oninput = () => { clearTimeout(t); const q = inp.value.trim(); if (!q) { items = []; draw(); return; } const s = ++seq;
    t = setTimeout(async () => { const r = await o.fetch(q); if (s !== seq) return; items = r; idx = items.length ? 0 : -1; draw(); }, o.debounce || 0); };
  inp.onkeydown = e => {
    if (e.key === "ArrowDown" || e.key === "ArrowUp") { if (!items.length) return; e.preventDefault(); idx = (idx + (e.key === "ArrowDown" ? 1 : items.length - 1)) % items.length; draw(); }
    else if (e.key === "Enter" || (e.key === "Tab" && inp.value.trim() && items.length)) {
      if (list.classList.contains("open") && idx >= 0) { e.preventDefault(); pick(items[idx]); }
      else if (inp.value.trim() && o.free) { e.preventDefault(); const v = o.free(inp.value.trim()); if (v) pick({value: v}); }
      else if (e.key === "Enter" && o.enter) { e.preventDefault(); o.enter(); }
    }
    else if (e.key === "Escape" && list.classList.contains("open")) { e.preventDefault(); e.stopPropagation(); items = []; draw(); }
    else if (e.key === "Backspace" && !inp.value && o.chips().length) { o.remove(o.chips().length - 1); drawChips(); }
  };
  inp.onblur = () => setTimeout(() => { items = []; draw(); }, 150);
  list.onmousedown = e => { const d = e.target.closest("[data-i]"); if (d) { e.preventDefault(); pick(items[+d.dataset.i]); } };
  drawChips();
  return {input: inp, redraw: drawChips};
}

/* =====================================================================
   voices
   ===================================================================== */
async function loadVoices() { try { S.voices = await api("/api/voices", {quiet: true}); } catch (e) { S.voices = []; } }
const creatorFetch = async q => { try { return (await api(`/api/creators?q=${encodeURIComponent(q)}`)).map(c => ({value: c.name, label: c.name, sub: `${c.count} item${c.count === 1 ? "" : "s"}${c.roles.includes("author") ? "" : " · " + c.roles.join(", ")}`})); } catch (e) { return []; } };
let vAC;
async function openVoice(id) {
  let v; try { v = await api(`/api/voices/${id}`); } catch (e) { return errN(e.message); }
  S.voiceEdit = v; showView("voiceView"); clog("view.voice", {id});
  $("vTitle").textContent = v.name; $("vName").value = v.name; $("vSlug").value = v.slug;
  $("vProfile").value = v.profile || ""; $("vNotes").value = v.notes || ""; $("vSaved").textContent = "";
  vAC = makeAC($("vAuthorsAC"), {placeholder: "Add an author", chipIcon: "user", chips: () => S.voiceEdit.authors, debounce: 200, fetch: creatorFetch,
    add: val => patchVoice({authors: [...S.voiceEdit.authors, val]}), remove: i => patchVoice({authors: S.voiceEdit.authors.filter((x, j) => j !== i)}), free: x => x});
  renderVoiceWorks(); paintKeys($("voiceView"));
}
function renderVoiceWorks() {
  const v = S.voiceEdit, all = [...v.works.map(w => ({...w, inc: true})), ...v.excluded_works.map(w => ({...w, inc: false}))];
  $("vWorks").innerHTML = all.map(w => `<label class="${w.inc ? "" : "out"}"><input type="checkbox" data-k="${w.key}" ${w.inc ? "checked" : ""}><span dir="auto">${esc(w.authors)} (${esc(w.year)}) ${esc(w.title)}${w.coauthors && w.coauthors.length ? ` <span class="muted">· with ${esc(w.coauthors.join(", "))}</span>` : ""}${w.language ? ` <span class="muted">· ${esc(w.language)}</span>` : ""}${w.added ? ` <span class="via">added</span>` : ""}</span></label>`).join("") || `<div class="note" style="padding:6px">No works yet.</div>`;
}
$("vWorks").addEventListener("change", e => { const k = e.target.dataset.k; if (k) voiceWork(k, e.target.checked); });
async function patchVoice(fields) {
  try { S.voiceEdit = await api(`/api/voices/${S.voiceEdit.id}`, {method: "PATCH", body: JSON.stringify(fields)});
    vAC && vAC.redraw(); renderVoiceWorks(); $("vTitle").textContent = S.voiceEdit.name; return true; }
  catch (e) { errN(e.message); return false; }
}
async function voiceWork(key, include) {
  const v = S.voiceEdit, inc = new Set(v.include || []), exc = new Set(v.exclude || []);
  if (include) { exc.delete(key); if (!v.works.some(w => w.key === key)) inc.add(key); } else { inc.delete(key); exc.add(key); }
  await patchVoice({include: [...inc], exclude: [...exc]});
}
/* A voice saves itself as you type (a moment after you stop), when a field loses the keyboard, on ↵ in its name or
   command, on ⌘S, and when you leave the page: there's no Save button to forget. */
let voiceT = null;
const voiceFields = () => ({name: $("vName").value, slug: $("vSlug").value, profile: $("vProfile").value, notes: $("vNotes").value});
function voiceChanged() {
  if (!S.voiceEdit) return;
  $("vSaved").textContent = "Edited"; clearTimeout(voiceT); voiceT = setTimeout(saveVoice, 900);
}
async function saveVoice(opts = {}) {
  clearTimeout(voiceT); voiceT = null;
  if (!S.voiceEdit) return;
  const f = voiceFields(), v = S.voiceEdit;
  if (f.name === v.name && f.slug === v.slug && f.profile === (v.profile || "") && f.notes === (v.notes || "")) { $("vSaved").textContent = "Saved"; return; }
  if (!f.name.trim()) { $("vSaved").textContent = "Not saved: a voice needs a name"; return; }
  $("vSaved").textContent = "Saving…";
  try {
    S.voiceEdit = await api(`/api/voices/${v.id}`, {method: "PATCH", body: JSON.stringify(f), quiet: true, keepalive: !!opts.leaving});
    $("vTitle").textContent = S.voiceEdit.name; $("vSaved").textContent = "Saved";
  } catch (e) { $("vSaved").textContent = "Not saved: " + e.message; }
}
["vName", "vSlug", "vProfile", "vNotes"].forEach(id => {
  $(id).addEventListener("input", voiceChanged);
  $(id).addEventListener("blur", () => { if (voiceT) saveVoice(); });
});
["vName", "vSlug"].forEach(id => $(id).addEventListener("keydown", e => { if (e.key === "Enter" && !e.isComposing) { e.preventDefault(); saveVoice(); e.target.blur(); } }));
window.addEventListener("pagehide", () => { if (voiceT) saveVoice({leaving: true}); });
// ⌘S saves a voice now (it saves on its own too).
document.addEventListener("keydown", e => {
  if (!(e.metaKey && !e.shiftKey && !e.altKey && e.key.toLowerCase() === "s")) return;
  e.preventDefault();
  if (S.screen === "voice") saveVoice();
});
// A click outside the Repeat editor closes it (what it holds is already saved).
document.addEventListener("mousedown", e => {
  const pop = $("repeatPop");
  if (pop && !pop.hidden && !pop.contains(e.target) && !e.target.closest("#btnRepeat")) pop.hidden = true;
});
async function draftVoice() {
  if ($("vProfile").value.trim() && !confirm("Replace the profile with a new draft?\n\nThe new draft is written from the texts. Copy the current profile first if you want to keep it.")) return;
  const b = $("vDraft"); b.disabled = true;
  try {
    // The server reads on, round after round, until every work has been read (or five rounds).
    const r = await api(`/api/voices/${S.voiceEdit.id}/draft`, {method: "POST", body: JSON.stringify({})});
    $("vProfile").value = r.profile; cfgGrow($("vProfile")); await patchVoice({profile: r.profile});
    ok(r.exhausted ? "Draft saved. Some works are still unread: Draft again to go on from it." : "Profile drafted and saved. Edit it as you like.", true);
  }
  catch (e) { errN(e.message); }
  b.disabled = false;
}
async function deleteVoice() {
  const v = S.voiceEdit; if (!v || !confirm(`Delete the voice “${v.name}”?\n\nConversations keep their answers.`)) return;
  try { await api(`/api/voices/${v.id}`, {method: "DELETE", quiet: true}); ok(`Voice “${v.name}” deleted.`, true); showNothing(); } catch (e) { errN(e.message); }
}

/* =====================================================================
   views: one at a time — a Settings pane (or the Feedback reports), a voice, a context; or none (only a sheet)
   ===================================================================== */
function showView(id) {
  if (S.cfg && S.cfg.inCard && (id === "voiceView" || id === "ctxView")) { S.screen = id === "voiceView" ? "voice" : "ctxview"; return; }   // shown in a Configure card instead
  S.screen = id === "settings" ? "settings" : id === "voiceView" ? "voice" : id === "ctxView" ? "ctxview" : id === "cfgView" ? "configure" : id === "fbView" ? "newreport" : id === "hwView" ? "howitworks" : id === "ncView" ? "newconv" : "none";
  ["settings", "voiceView", "ctxView", "cfgView", "fbView", "hwView", "ncView"].forEach(x => $(x).style.display = x === id ? "block" : "none");
}
/* Nothing left to show on this page (its voice was deleted): the Mac app goes back to where you were. */
function showNothing() {
  if (S.cfg && S.cfg.inCard) { cfgGone(S.cfg.open); return; }   // deleted from its card: the list again
  showView(null); tell("close");
}
/* Each page's name and its line (0.44.38: only Configure's pages had them). The Corpus's parts by part; its settings
   part is Settings → Corpus. */
const PANE_HEAD = {
  appearance: ["Appearance", "How Hoopoe looks: the window, conversations and the app's icon."],
  activity: ["Activity Log", ""],
  feedback: ["Feedback Reports", "Your problem reports, each with the app's logs. Tick the ones to send, then export them as one document and a zip."],
  sources: ["Sources", "What the Corpus holds: your library, your notebooks and websites, and how up to date it is."],
  snapshots: ["Snapshots", "The Corpus saved to a file: to keep a copy, or to move it to another Mac."],
  log: ["Log", "Every update and task, newest first: open one for its steps and its log."],
  settings: ["Corpus", "How the Corpus is read and kept: your library's tags, reading files, search and upkeep."],
};
function paneHead() {
  const t = S.settingsTab, [title, lead] = PANE_HEAD[t === "index" ? (S.part || "sources") : t] || ["", ""];
  $("paneTitle").textContent = title;   // no line under it (0.44.49)
}
/* A pane of the Settings window (appearance, index, updates, activity), or the Feedback reports ("feedback"). */
function showSettings(tab) {
  showView("settings"); renderSwatches(); tabify($("pane-appearance"));
  const t = S.settingsTab = tab || S.settingsTab || "appearance";
  document.body.dataset.tab = t; paneHead();
  document.querySelectorAll(".pane").forEach(p => p.classList.toggle("on", p.id === "pane-" + t));
  if (t === "index") { S.askedFailed = false; S.failedCount = null; loadIndexSettings(); loadMaintenance(); loadRepeat(); }
  if (t === "feedback") loadFeedback();
  if (t === "activity") loadActivity();
}

/* ⓘ beside a setting: its explanation, shown while the pointer (or the keyboard) is on it. */
const info = html => `<span class="info" tabindex="0" aria-label="About this">i<span class="tip" role="tooltip">${html}</span></span>`;
// The explanation floats over everything (fixed), so a card's edge never cuts it off; it stays on screen.
document.addEventListener("mouseover", e => placeTip(e.target.closest && e.target.closest(".info, .bang")));
document.addEventListener("focusin", e => placeTip(e.target.closest && e.target.closest(".info, .bang")));
function placeTip(el) {
  if (!el) return;
  const t = el.querySelector(".tip"); if (!t) return;
  const r = el.getBoundingClientRect(), w = Math.min(300, innerWidth - 24);
  t.style.width = w + "px";
  t.style.left = Math.max(12, Math.min(r.left - 12, innerWidth - w - 12)) + "px";
  const below = r.bottom + 8, h = t.offsetHeight || 80;
  t.style.top = (below + h > innerHeight - 8 ? Math.max(8, r.top - h - 8) : below) + "px";
}

/* ---------- checking what's typed in Settings ----------
   Every editable box with a rule: a wavy red line under just the entry that's wrong (as the spell checker does) and a
   red ! at the box's right whose explanation shows on hover. A box with a mistake isn't saved: it keeps its last good
   value, and Esc puts that back. */
const okSite = s => /^(?=.{1,253}$)([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,}(:\d+)?(\/[^\s;]*)?$/i.test(s.replace(/^https?:\/\//i, ""));
// Entries separated by `sep`, each tested: [{start, end, why}] for the ones that fail.
// `many` words it once for several (“a” and “b” aren't sites…) instead of repeating the sentence.
const eachEntry = (sep, test, many) => v => {
  const out = []; let at = 0;
  for (const part of v.split(sep)) {
    const lead = part.length - part.trimStart().length, t = part.trim();
    const why = t ? test(t) : "";
    if (why) out.push({start: at + lead, end: at + lead + t.length, why});
    at += part.length + sep.length;
  }
  if (out.length > 1 && many) {
    const names = out.map(b => `“${v.slice(b.start, b.end)}”`);
    out.forEach(b => b.why = many(names.slice(0, -1).join(", ") + " and " + names[names.length - 1]));
    out.joined = true;
  }
  return out;
};
const wholeBox = test => v => { const why = test(v); return why ? [{start: 0, end: v.length || 0, why}] : []; };
const RULES = {
  "set-WEB_DOMAINS": eachEntry("\n", s => okSite(s) ? "" : `“${s}” isn't a site: use a domain like iep.utm.edu, optionally with a path.`,
                               l => `${l} aren't sites: use domains like iep.utm.edu, optionally with a path.`),
  "set-NOTES_EXCLUDE": eachEntry(",", s => s.includes("/") ? `“${s}” has a /: give folder names, not paths.` : "",
                                 l => `${l} have a /: give folder names, not paths.`),
  "set-NOTEXT_TAG": wholeBox(v => !v.trim() ? "The tag needs a name." : v.trim().length > 100 ? "At most 100 characters." : ""),
  "set-READ_TAG": wholeBox(v => !v.trim() ? "The tag needs a name." : v.trim().length > 100 ? "At most 100 characters." : ""),
  "set-OCR_LANGS": eachEntry("+", s => /^[a-z]{3}(_[a-z]+)*$/i.test(s) ? "" : `“${s}” isn't a Tesseract language code (like eng, fra, fas, chi_sim).`,
                             l => `${l} aren't Tesseract language codes (like eng, fra, fas, chi_sim).`),
  "set-EMBED_MODEL-other": wholeBox(v => !v.trim() || /^[\w.\-\/]+(:[\w.\-]+)?$/.test(v.trim()) ? "" : "An Ollama model name, like bge-m3 or nomic-embed-text."),
  "set-RERANK_MODEL-other": wholeBox(v => !v.trim() || /^[\w.-]+\/[\w.-]+$/.test(v.trim()) ? "" : "A Hugging Face name, like BAAI/bge-reranker-v2-m3."),
  "set-MISREAD_BELOW": wholeBox(v => { const n = Number(v); return v !== "" && Number.isInteger(n) && n >= 50 && n <= 100 ? "" : "A whole number from 50 to 100."; }),
};
const isBad = el => !!(el && el.dataset.bad);
function attachChecks(root = document) {
  for (const [id, rule] of Object.entries(RULES)) {
    const el = root.querySelector ? root.querySelector("#" + CSS.escape(id)) : null;
    if (!el || el.dataset.checked) continue;
    el.dataset.checked = "1";
    el.dataset.good = el.value;
    const wrap = document.createElement("span");
    wrap.className = "vf" + (el.classList.contains("tagname") ? " inline" : "");
    if (el.style.marginTop) { wrap.style.marginTop = el.style.marginTop; el.style.marginTop = "0"; }
    el.parentNode.insertBefore(wrap, el);
    wrap.appendChild(el);
    const mirror = document.createElement("span"); mirror.className = "mirror"; mirror.setAttribute("aria-hidden", "true");
    const bang = document.createElement("span"); bang.className = "bang"; bang.tabIndex = 0;
    bang.innerHTML = `!<span class="tip" role="tooltip"></span>`;
    wrap.append(mirror, bang);
    const cs = getComputedStyle(el);
    for (const p of ["paddingTop", "paddingRight", "paddingBottom", "paddingLeft", "borderTopWidth", "borderLeftWidth", "fontFamily", "fontSize", "fontWeight", "letterSpacing", "lineHeight"]) mirror.style[p] = cs[p];
    mirror.style.borderStyle = "solid"; mirror.style.borderColor = "transparent";
    const run = () => {
      const v = el.value, bad = rule(v);
      wrap.classList.toggle("bad", bad.length > 0);
      if (bad.length) el.dataset.bad = "1"; else delete el.dataset.bad;
      bang.querySelector(".tip").textContent = bad.length === 1 || bad.joined ? (bad[0] || {}).why || "" : bad.map(b => b.why).join(" ");
      let html = "", at = 0;
      for (const b of bad) { html += esc(v.slice(at, b.start)) + `<u>${esc(v.slice(b.start, b.end)) || "&nbsp;&nbsp;"}</u>`; at = b.end; }
      mirror.innerHTML = html + esc(v.slice(at));
      mirror.scrollLeft = el.scrollLeft; mirror.scrollTop = el.scrollTop;
      el.setAttribute("aria-invalid", bad.length ? "true" : "false");
      if (typeof idxDirty === "function") idxDirty();
    };
    el.addEventListener("input", run);
    el.addEventListener("scroll", () => { mirror.scrollLeft = el.scrollLeft; mirror.scrollTop = el.scrollTop; });
    el.addEventListener("keyup", () => { mirror.scrollLeft = el.scrollLeft; mirror.scrollTop = el.scrollTop; });
    // Esc in a box with a mistake: its saved value back (and Settings stays open).
    el.addEventListener("keydown", e => {
      if (e.key === "Escape" && isBad(el)) { e.preventDefault(); e.stopPropagation(); el.value = el.dataset.good || ""; run(); }
    });
    el._check = run;
    run();
  }
}

/* ---------- index settings ---------- */
async function loadIndexSettings() {
  $("slist").innerHTML = "";   // nothing until the settings come (a placeholder's margin moved the page when replaced)
  S.idxOrig = {}; idxDirty();
  try {
    const d = await api("/api/index/settings");
    const by = Object.fromEntries((d.settings || []).map(x => [x.key, x]));
    const val = k => (by[k] || {}).value ?? "";
    // The settings as rows (0.44.21, layouts.html's A): what a setting is on the left, a short line under it when it
    // needs one; its control on the right, sized to what it holds; a section a small heading over its rows; what
    // depends on a switch, indented under it and shown only while it is on.
    const sw = (k, reveals = "") => `<input type="checkbox" id="set-${k}" data-yn data-reveals="${reveals}" ${val(k) === "yes" ? "checked" : ""}>`;
    const row = (label, small, control, cls = "") => `<div class="srow ${cls}"><div class="sl"><b>${label}</b>${small ? `<small>${small}</small>` : ""}</div><div class="sc">${control}</div></div>`;
    const sec = (title, rows, extra = "") => `<h3 class="sh">${title}</h3>${extra}<div class="srows">${rows}</div>`;
    // what depends on a switch stays in place, greyed and disabled while it's off (no jump when it's turned on)
    const under = (id, shown, rows) => `<div id="${id}" class="dep ${shown ? "" : "off"}">${rows}</div>`;
    const pathBox = (k, pick = true) => `<textarea class="f path" id="set-${k}" readonly rows="1" wrap="off" title="${esc(val(k))}">${esc(val(k))}</textarea>${pick ? `<button class="btn" type="button" onclick="pickInto('set-${k}', 'folder')">${val(k) ? "Change…" : "Choose…"}</button>` : ""}`;
    const field = (k, ph = "", size = 24, cls = "") => `<input class="f ${cls}" id="set-${k}" value="${esc(val(k))}" placeholder="${esc(ph)}" size="${size}" spellcheck="false">`;
    // a list kept as "a; b": a line each, as tall as the list (0.44.58)
    const linesBox = (k, ph) => `<textarea class="f mono lines" id="set-${k}" data-lines rows="6" wrap="off" placeholder="${esc(ph)}" spellcheck="false">${esc(toLines(val(k)))}</textarea>`;
    const pick = (k, kind, ph) => `<select id="set-${k}" data-models="${kind}" data-cur="${esc(val(k))}"><option value="${esc(val(k))}" selected>${esc(val(k))}</option><option value="" disabled>Looking up the models…</option></select><input class="f" id="set-${k}-other" placeholder="${esc(ph)}" hidden size="26">`;
    const tags = ["ZOTERO_TAGS", "MISREAD_TAGGING", "READ_TAGGING"].some(k => val(k) === "yes");
    // 0.44.27: what is read stays in the Corpus (Sources); how it is read is Settings → Corpus (the Settings part,
    // shown only in the Settings window); the snapshots have a part of their own.
    const TABS = {
      Sources: `${sec("Library",
          row("PDF and EPUB folder", "", pathBox("PDF_DIR"))
          + row("Read whole books", "Past Zotero's 200-page limit", sw("WHOLE_TEXT"))
          + `<div id="retryBox"></div>`)}
        ${sec("Notebooks", `<div id="vaultList" class="srcstate">Asking your notebook app…</div>`
          + `<div id="vaultMore" hidden>${row("Skip folders", "", field("NOTES_EXCLUDE", ".obsidian, .trash, Templates", 26))}</div>`)}
        ${sec("Websites", row("Sites", "", linesBox("WEB_DOMAINS", "iep.utm.edu\nplato.stanford.edu/entries/"), "stack wide"))}`,
      Snapshots: `<div class="srows">${(
          row("Save the Corpus to a file", "", `<button class="btn" id="btnExport" data-cmd="snapshot.export">Export…</button>`)
          + row("Install a snapshot", "", `<button class="btn" id="btnImport" data-cmd="snapshot.import">Import…</button>`)
          + row("Look inside a snapshot", "", `<button class="btn" id="btnInspect" onclick="inspectSnap()">Inspect…</button>`)
          + `<div id="snapInspect"></div>`
          + row("Snapshot folder", `<span id="snapFolder">The folder Export… last wrote to.</span>`, `<button class="btn" id="btnSnapFolder" onclick="revealSnapFolder()" disabled>Show in Finder</button>`))}</div>
        <div id="snapFiles" class="snapfiles">…</div>`,
      Log: `<div id="job"></div><div id="hist" class="muted">…</div>`,
      Settings: `${sec("Library tags",
          row("Tag items with no attachment", "Web snapshots and links don't count", field("NOTEXT_TAG", "hoopoe_noattachment", 20, "tagname") + sw("ZOTERO_TAGS", "under-ZOTERO_TAGS"))
          + row("Tag items with poor text", "", field("MISREAD_TAG", "hoopoe_misread", 20, "tagname") + sw("MISREAD_TAGGING", "under-ZOTERO_TAGS"))
          + row("Tag items your notebooks cite", "", field("READ_TAG", "read", 20, "tagname") + sw("READ_TAGGING", "under-ZOTERO_TAGS"))
          + under("under-ZOTERO_TAGS", tags, row("Debug Bridge token", `Zotero → Settings → Advanced → Config Editor → <code>extensions.zotero.debug-bridge.token</code> <span id="bridgeState"></span>`, `<input class="f mono" type="password" id="bridgeToken" autocomplete="off" placeholder="…" size="18" title="Saved when you paste it or press ↵">`, "sub")))}
        ${sec("Reading",
          row("Fix EPUBs that open blank", "", sw("FIX_EPUBS"))
          + row("OCR scanned PDFs", "", sw("OCR_ENABLED", "under-OCR_ENABLED"))
          + under("under-OCR_ENABLED", val("OCR_ENABLED") === "yes",
              row("Engine", "", `<select id="set-OCR_ENGINE"><option value="apple" ${val("OCR_ENGINE") !== "tesseract" ? "selected" : ""}>Apple · Latin scripts</option><option value="tesseract" ${val("OCR_ENGINE") === "tesseract" ? "selected" : ""}>Tesseract · more languages</option></select>`, "sub")
              + row("Languages", "", field("OCR_LANGS", "eng+fra+fas", 14, "mono").replace("<input ", '<input data-needs="set-OCR_ENGINE=tesseract" '), "sub")
              + row("Keep originals", "", sw("BACKUP_ENABLED", "under-BACKUP_ENABLED"), "sub")
              + under("under-BACKUP_ENABLED", val("BACKUP_ENABLED") === "yes", row("Originals' folder", "", pathBox("BACKUP_DIR"), "sub")))
          + row("Read again below", "", `<input class="f num" id="set-MISREAD_BELOW" type="number" min="50" max="100" step="1" value="${esc(val("MISREAD_BELOW") || "92")}"> % text quality`))}
        ${sec("Search",
          row("Embedding model", `<span id="set-EMBED_MODEL-note"></span>`, pick("EMBED_MODEL", "embed", "An Ollama model name, e.g. bge-m3"))
          + row("Rerank results", "", sw("RERANK", "under-RERANK"))
          + under("under-RERANK", val("RERANK") === "yes", row("Reranker", `<span id="set-RERANK_MODEL-note"></span><span id="rerankState"></span>`, pick("RERANK_MODEL", "rerank", "A Hugging Face name, e.g. BAAI/bge-reranker-v2-m3"), "sub")))}
        ${sec("Upkeep",
          row("Compact after each update", "", sw("COMPACT", "under-COMPACT"))
          + under("under-COMPACT", val("COMPACT") === "yes",
              row("Compact when deleted passages reach", "", `<input class="f num" id="set-COMPACT_SHARE" type="number" min="1" max="90" step="1" value="${esc(val("COMPACT_SHARE") || "15")}" aria-label="Share of the Corpus"> % of the Corpus and <input class="f num" id="set-COMPACT_GB" type="number" min="0.1" max="100" step="0.1" value="${esc(val("COMPACT_GB") || "1")}" aria-label="Size"> GB`, "sub")))}`,
    };
    // The four parts, in the order of the Corpus's sidebar (0.40.1: no longer reordered, resized or laid out by hand:
    // each card is a link to its part). The part shown has its settings open here.
    S.cardNames = ["Sources", "Snapshots", "Log", "Settings"];
    S.openCard = null;
    const partCard = S.part && S.part !== "overview" ? S.part[0].toUpperCase() + S.part.slice(1) : null;
    $("slist").innerHTML = !d.available ? `<p class="err">The Corpus isn't set up on this Mac yet.</p>` :
      S.cardNames.map(n => `<section class="ipanel" data-g="${n}" role="tabpanel" hidden>
          <div class="ipbody">${TABS[n]}</div></section>`).join("")
      + `<p class="muted" id="idxDirty" hidden style="font-size:12px;margin-top:12px"></p>`;
    if (partCard && partCard in TABS) setTimeout(() => openCard(partCard), 0);   // its own part: shown, not as a panel
    S.idxVals = {web: val("WEB_DOMAINS"), embed: val("EMBED_MODEL"), rerank: val("RERANK") === "yes" ? val("RERANK_MODEL") : "", ocr: val("OCR_ENABLED") === "yes" ? (val("OCR_ENGINE") === "tesseract" ? "Tesseract " : "Apple ") + val("OCR_LANGS") : ""};
    renderCards();
    attachChecks($("slist"));
    if (!d.available) return;
    iconize($("slist"));
    if (S.snapFiles) renderSnapFiles(S.snapFiles);
    if (S.lastHistory) renderHistory(S.lastHistory);
    if (S.lastJob) { const j = $("job"); if (j) j._job = null; renderJob(S.lastJob); }
    // Ticking a box shows what depends on it.
    document.querySelectorAll("#slist input[data-reveals]").forEach(c => { if (c.dataset.reveals) c.addEventListener("change", () => { revealUnder(c.dataset.reveals); fitPaths($("slist")); }); });
    $("slist").querySelectorAll(".dep").forEach(u => revealUnder(u.id)); greyPairs($("slist"));
    $("slist").addEventListener("change", () => greyPairs($("slist")));
    tabify($("slist")); const fq = new URLSearchParams(location.search).get("find"); if (fq) showSetting(fq);   // from Settings' search
    S.idxOrig = Object.fromEntries((d.settings || []).filter(x => $("set-" + x.key)).map(x => [x.key, $("set-" + x.key).dataset.lines !== undefined ? toLines(x.value).split("\n").join("; ") : x.value ?? ""]));
    S.idxRb = Object.fromEntries((d.settings || []).map(x => [x.key, x.needs_rebuild]));
    // Saved as you go: a box when you press ↵ or leave it ("change"), a checkbox or menu when you change it.
    tell("settings");   // the app saves the box being typed in before the pane closes
    $("slist").oninput = e => { idxDirty(); if (e.target.id === "bridgeToken" && e.inputType === "insertFromPaste") saveBridgeToken(); };
    $("slist").onchange = () => { idxDirty(); if (idxChanged().length) saveIndexSettings(); };
    $("slist").onkeydown = e => {
      if (e.key !== "Enter" || e.isComposing || e.shiftKey || !e.target.matches("input")) return;
      e.preventDefault();
      if (e.target.id === "bridgeToken") return saveBridgeToken();
      if (e.target.type === "checkbox") { e.target.click(); return; }
      e.target.blur();   // leaving the box saves it
    };
    fitPaths($("slist"));
    document.querySelectorAll("#slist select[data-models]").forEach(loadModels);
    S.vaultSig = null; loadVaults(); watchSources(); rerankState(); bridgeState();
    if (S.snapFiles) renderSnapFiles(S.snapFiles);
    setButtonsBusy();
  } catch (e) { $("slist").innerHTML = `<p class="err">${esc(e.message)}</p>`; }
}
/* The Debug Bridge token: where Hoopoe found it, and whether Zotero accepts it. */
async function bridgeState(check) {
  const el = $("bridgeState"); if (!el) return;
  try {
    const b = check || await api("/api/zotero/bridge", {quiet: true});
    el.style.color = b.works === false ? "var(--warn)" : "";
    // only a problem is worth a word (the status list shows a working bridge); a working one adds nothing, so nothing moves
    el.textContent = b.works === false ? "⚠︎ " + (b.error || "Zotero didn't accept it.") : "";
    $("bridgeToken").placeholder = b.set ? "•••••• (saved; type a new one to replace it)" : "Paste the token";
  } catch (e) { el.textContent = e.message; }
}
async function saveBridgeToken() {
  const v = $("bridgeToken").value.trim();
  try { bridgeState(await api("/api/zotero/bridge", {method: "POST", body: JSON.stringify({token: v}), quiet: true})); $("bridgeToken").value = ""; }
  catch (e) { errN(e.message); }
}
/* Notes · Obsidian: a box for each vault Obsidian knows (ticking saves at once), and the folders to skip, shown only
   while Obsidian answers; otherwise just what's wrong. Asked again every few seconds while the Sources card is open,
   so opening Obsidian (or Zotero, for the References card) shows at once. */
async function loadVaults() {
  const box = $("vaultList"); if (!box) return;
  let v; try { v = await api("/api/vaults", {quiet: true}); } catch (e) { v = {error: e.message, vaults: []}; }
  const problem = !v.cli ? "Obsidian's command line is off. Turn it on in Obsidian: Settings → General → Command line interface."
    : v.error ? v.error : !v.vaults.length ? "Your notebook app knows no notebook." : "";
  const sig = problem || JSON.stringify([v.vaults, v.chosen]);
  if (sig === S.vaultSig) return;   // unchanged: leave the boxes alone
  S.vaultSig = sig;
  if ($("vaultMore")) $("vaultMore").hidden = !!problem;
  if (problem) { box.className = "srcstate"; box.textContent = problem; box.onchange = null; return; }
  const chosen = new Set(v.chosen || []);
  box.className = "";
  box.innerHTML = v.vaults.map(n => `<div class="srow"><div class="sl"><b>${esc(n)}</b></div><div class="sc"><input type="checkbox" data-vault="${esc(n)}" ${chosen.has(n) ? "checked" : ""}></div></div>`).join("");
  box.onchange = async e => {
    e.stopPropagation();   // not an unsaved setting: saved now
    const names = [...box.querySelectorAll("input[data-vault]")].filter(c => c.checked).map(c => c.dataset.vault);
    try {
      await api("/api/vaults/select", {method: "POST", body: JSON.stringify({names})});
      S.vaultSig = JSON.stringify([v.vaults, names]);
      ok(names.length ? `Notebooks indexed from ${names.join(", ")}: at the next update.` : "Notebooks won't be indexed.");
    } catch (x) { errN(x.message); S.vaultSig = null; loadVaults(); }
  };
}
function watchSources() {
  clearInterval(S.srcT);
  S.srcT = setInterval(() => {
    if (!$("vaultList") || document.hidden || !$("vaultList").offsetParent) return;   // the Sources card is closed
    loadVaults();
  }, 3000);
}
/* Under the reranking checkbox: whether the model is downloading, ready, or why it couldn't load. */
async function rerankState() {
  const el = $("rerankState"); if (!el) return;
  let r; try { r = (await api("/api/status", {quiet: true})).rerank; } catch (e) { return; }
  if (!r) return;
  const box = $("set-RERANK"), on = box ? box.checked : r.on;
  const text = !on ? "" : r.state === "loading" ? `⏳ Getting ${r.model} ready (the first time: downloading it)…`
    : r.ready ? `✓ ${r.model} loaded.` : r.state === "failed" ? "⚠︎ Couldn't load the reranker: " + r.error + ". Searches use the Corpus's order meanwhile."
    : "The reranker loads with the first search (or now, while this pane is open).";
  el.textContent = text; el.style.color = r.state === "failed" && on ? "var(--warn)" : "";
  if (on && r.state === "loading" && S.settingsTab === "index") setTimeout(rerankState, 3000);
}

/* Path fields as tall as their path, so the whole of it shows (also when the window is resized). */
function fitPaths(root) {
  (root || document).querySelectorAll("textarea.path").forEach(t => {
    if (!t.offsetParent) return;   // on a hidden tab it measures 0: fitted when its tab is shown
    t.style.height = "auto"; t.style.height = t.scrollHeight + 2 + "px";
  });
}
window.addEventListener("resize", () => fitPaths());
// The window can open with no size yet, or a pane hidden: fit again whenever the settings list changes size.
if (window.ResizeObserver && $("slist")) { let w = 0; new ResizeObserver(es => { const nw = es[0].contentRect.width; if (nw !== w) { w = nw; fitPaths($("slist")); } }).observe($("slist")); }
async function pickInto(id, kind) {
  try {
    const path = await pickPath(kind, "Folder (full path):");
    if (path) { $(id).value = path.replace(/\/$/, ""); fitPaths($(id).parentNode); idxDirty(); if (idxChanged().length) saveIndexSettings(); }
  } catch (e) { errN(e.message); }
}
/* A setting's value as the index tool writes it: a checkbox is yes or no. */
const toLines = v => (v || "").split(/\s*[;\n]\s*/).filter(Boolean).join("\n");
const idxVal = el => el.dataset.lines !== undefined ? toLines(el.value).split("\n").join("; ") : el.dataset.yn !== undefined ? (el.checked ? "yes" : "no")
  : el.dataset.models && el.value === "__other" ? $(el.id + "-other").value.trim() || el.dataset.cur : el.value;

/* Fill a model dropdown from the live list (Ollama's or Hugging Face's), keeping the current choice. */
async function loadModels(sel) {
  const note = $(sel.id + "-note"), cur = sel.dataset.cur;
  let d; try { d = await api("/api/index/models?kind=" + sel.dataset.models, {quiet: true}); }
  catch (e) { d = {options: [], errors: [e.message]}; }
  const chosen = sel.value === "__other" ? "__other" : sel.value || cur;
  // Closed, the menu shows only the model's name ("jina-reranker-v3"); open, each option has its note (on this Mac,
  // downloads). 0.44.42: the full label of the longest option set the menu's width and ran over the row's label.
  sel.innerHTML = d.options.map(o => `<option value="${esc(o.id)}" data-full="${esc(o.id + (o.note ? " — " + o.note : ""))}" data-short="${esc(o.id.split("/").pop())}">${esc(o.id)}</option>`).join("")
    + `<option value="__other" data-full="Other…" data-short="Other…">Other…</option>`;
  // closed: every option short, so the widest no longer sets the width; open: full, the width held so nothing jumps
  const labels = open => { sel.style.width = open ? sel.offsetWidth + "px" : "";
    [...sel.options].forEach(o => { if (o.dataset.full) o.textContent = open ? o.dataset.full : o.dataset.short; }); };
  sel.addEventListener("mousedown", () => labels(true)); sel.addEventListener("keydown", e => { if (e.key === " " || e.key.startsWith("Arrow")) labels(true); });
  sel.addEventListener("blur", () => labels(false)); sel.addEventListener("change", () => labels(false));
  sel.value = [...sel.options].some(o => o.value === chosen) ? chosen : cur;
  if (sel.value !== chosen && chosen !== "__other") sel.value = cur;
  labels(false);
  const other = $(sel.id + "-other");
  sel.onchange = () => { other.hidden = sel.value !== "__other"; if (!other.hidden) other.focus(); idxDirty(); };
  note.textContent = !d.options.length && d.errors && d.errors.length ? "Couldn't list the models" : "";   // the reasons are in Activity
  if (d.errors && d.errors.length) activity(d.errors.join(" · "), "info", "technical");
}
const idxChanged = () => Object.keys(S.idxOrig || {}).filter(k => $("set-" + k) && !isBad($("set-" + k)) && !isBad($("set-" + k + "-other")) && idxVal($("set-" + k)) !== S.idxOrig[k]);
/* A box with a mistake isn't saved: say so under the settings. */
function idxDirty() {
  const el = $("idxDirty"); if (!el) return;
  const bad = $("slist").querySelectorAll("[data-bad]").length;
  el.hidden = !bad;
  el.textContent = bad > 1 ? `${bad} boxes have a mistake (marked): fix them to save them, or Esc in each for its saved value.`
    : bad ? "A box has a mistake (marked): fix it to save it, or Esc for its saved value." : "";
}
/* Put a box back to its saved value (a change you didn't confirm). */
function idxRevert(key) {
  const el = $("set-" + key), v = S.idxOrig[key]; if (!el) return;
  if (el.dataset.yn !== undefined) el.checked = v === "yes";
  else if (el.dataset.models) { el.value = [...el.options].some(o => o.value === v) ? v : "__other"; const o = $(el.id + "-other"); if (o) { o.value = el.value === "__other" ? v : ""; o.hidden = el.value !== "__other"; } }
  else el.value = el.dataset.lines !== undefined ? toLines(v) : v;
  if (el.dataset.reveals) revealUnder(el.dataset.reveals);
}
async function saveIndexSettings() {
  let keys = idxChanged(); if (!keys.length) return;
  if (S.idxSaving) return; S.idxSaving = true;
  try {
  if (keys.some(k => S.idxRb[k]) && !confirm("Save anyway?\n\nThis only affects existing passages after a full rebuild of the Corpus, which takes many hours.")) {
    keys.filter(k => S.idxRb[k]).forEach(idxRevert);
    keys = keys.filter(k => !S.idxRb[k]);
    if (!keys.length) return;
  }
  for (const key of keys) {
    const value = idxVal($("set-" + key));
    try { await api("/api/index/settings", {method: "POST", body: JSON.stringify({key, value})}); S.idxOrig[key] = value; $("set-" + key).dataset.good = $("set-" + key).value; }
    catch (e) { errN(`${key}: ${e.message}`); break; }
  }
  // say what was saved (0.44.44: "Saved." alone in Activity)
  const what = keys.map(k => { const r = $("set-" + k) && $("set-" + k).closest(".srow"); return (r && r.querySelector(".sl b") || {}).textContent || k; });
  idxDirty(); ok(`Saved: ${[...new Set(what)].join(", ")}.`);   // in Activity only: a setting change sends no notice
  if (keys.includes("RERANK") || keys.includes("RERANK_MODEL")) setTimeout(rerankState, 500);
  } finally { S.idxSaving = false; }
}

/* ---------- snapshot and maintenance ---------- */
let maintT;
async function loadMaintenance() {
  clearTimeout(maintT);
  let d; try { d = await api("/api/maintenance"); } catch (e) { $("snapInfo").innerHTML = `<span class="err">${esc(e.message)}</span>`; return; }
  const running = d.job && !d.job.finished;
  S.jobRunning = !!running;
  S.idxBusy = !!(running || (d.snapshot && d.snapshot.busy));
  S.snapFiles = d.files;
  // From the last finished update: how many items it skipped because their text extraction failed before.
  // How many items are skipped because their text extraction failed: the last finished update's count at once, then
  // the index's own count (right even when the update ran outside Hoopoe or was cut off), asked once per visit.
  const lastUp = [d.job, ...(d.history || [])].find(h => h && h.kind === "update" && h.finished);
  const ix = lastUp && (lastUp.stages || []).find(st => st.id === "index");
  if (S.failedCount == null) S.skippedFailed = (ix && ix.counts && ix.counts.skipped_failed) || 0;
  if (!S.askedFailed && !running) {
    S.askedFailed = true;
    api("/api/index/failed", {quiet: true}).then(r => {
      if (r.count == null) return;
      S.failedCount = S.skippedFailed = r.count;
      if (S.lastSnap) renderSnapInfo(S.lastSnap);
    }).catch(() => {});
  }
  // Only what OCR did; the text quality is the card's (0.44.41)

  S.exporting = !!(running && d.job.kind === "export");
  renderSnapInfo(d.snapshot); renderSnapFiles(d.files); renderJob(d.job); renderHistory(d.history);
  setButtonsBusy();
  S.unfinished = running ? null : d.unfinished;
  S.lastDone = [d.job, ...(d.history || [])].find(h => h && h.kind === "update" && h.finished && h.result !== "cancelled") || null;
  renderStopped(S.unfinished);
  ixControls();
  S.wasRunning = !!running;
  renderCards();
  const stamping = d.snapshot && d.snapshot.stamping;
  if (S.screen === "settings" && S.settingsTab === "index" && (running || stamping || (d.snapshot && d.snapshot.busy))) maintT = setTimeout(loadMaintenance, running ? 1000 : stamping ? 2500 : 5000);
}
/* Update's "Retry items that gave no text": for the next update only, then off again (0.38.10: it was on by
   default and stayed on, so every update cleared and re-read the same 21 items, for nothing, in about 25 minutes). */
function retryOn() { try { return localStorage.getItem("hoopoe.retryOnce") === "yes"; } catch (e) { return false; } }
function setRetry(on) { try { localStorage.setItem("hoopoe.retryOnce", on ? "yes" : "no"); localStorage.removeItem("hoopoe.retryFailed"); } catch (e) {} }
/* The body of an Update request: the retry, if asked for, goes with this update and is then forgotten. */
function updateBody() { const r = retryOn(); setRetry(false); const c = $("retryChk"); if (c) c.checked = false; return JSON.stringify({retry_failed: r}); }
/* While a task runs (or an update started elsewhere), the buttons that would start another wait. */
function setButtonsBusy() { ["btnExport", "btnImport", "btnInspect", "retryChk"].forEach(id => { if ($(id)) $(id).disabled = !!S.idxBusy; }); ixControls(); }
function renderSnapInfo(s) {
  S.lastSnap = s;
  if (!s || s.error) { setHTML("snapInfo", `<span class="err">${esc((s && s.error) || "Couldn't read the Corpus's version.")}</span>`); return; }
  const i = s.index || {};
  const rc = s.read_copy && s.read_copy.id;
  // Items whose text extraction failed are skipped until they change; ticking this makes the next Update try
  // them again, once (worth it after turning OCR on, or adding an OCR language). Off unless you tick it.
  setHTML("retryBox", `<div class="srow"><div class="sl"><b>Retry the items that gave no text${S.skippedFailed ? ` (${S.skippedFailed})` : ""}</b><small>In the next update only.</small></div>
      <div class="sc"><input type="checkbox" id="retryChk" ${retryOn() ? "checked" : ""} ${S.idxBusy ? "disabled" : ""} onchange="setRetry(this.checked)"></div></div>`);
  // The card's first line: the version (its dot: green, the accent while an update runs, amber while one is paused);
  // what to know about it is a notice under the card.
  setHTML("snapInfo", `<span class="ixdot"></span><span>${i.id ? `Corpus of ${verTag(i.id)}` : s.stamping ? "Giving the Corpus its version…" : "No version yet"}</span>`);
  // A notice that only informs has a grey dot; amber is for what needs you (0.44.41)
  setHTML("ixNotes", [
    i.id && rc && rc !== i.id ? [`Hoopoe still searches the copy of ${verTag(rc)}: the newer one comes in when the running update finishes.`, 1] : "",
    i.id && !rc ? ["Hoopoe has no copy of its own yet: searches use the working copy.", 1] : "",
    !i.id && s.stamping ? ["It has none yet: it was built before versions, or its last update stopped early. This takes a minute.", 1] : "",
    !i.id && !s.stamping ? ["Hoopoe couldn't give the Corpus a version: see Help → Activity Log. Update gives it one.", 0] : "",
  ].filter(Boolean).map(([t, info]) => `<div class="srcstate${info ? " inform" : ""}">${t}</div>`).join(""));   // (verTag's markup; the rest is ours)
  renderCards();
  if (s.busy) showJobs(); else setHTML("jobsBox", "");
}
function revealSnapFolder() { if (S.snapDir) revealPath(S.snapDir); }
/* Inspect…: what a snapshot holds and how it stands to this Mac's Corpus, shown under the row, with Import… there. */
async function inspectSnap(file) {
  file = file || await pickPath("file", "Snapshot file to inspect (full path to the .hoopoesnap file):"); if (!file) return;
  const box = $("snapInspect"); if (!box) return;
  setHTML(box, `<div class="srow sub"><div class="sl"><small>Reading ${esc(file.split("/").pop())}…</small></div></div>`);
  let info;
  try { info = await api("/api/snapshot/inspect", {method: "POST", body: JSON.stringify({path: file})}); } catch (e) { setHTML(box, ""); return errN(e.message); }
  if (info.error) { setHTML(box, `<div class="srow sub"><div class="sl"><small class="err">${esc(info.error)}</small></div></div>`); return; }
  const sn = info.snapshot, cur = info.current || {};
  const rel = {older: "older than this Mac's", same: "the one this Mac has", newer: "newer than this Mac's"}[info.relation] || "";
  setHTML(box, `<div class="srow sub snapinfo"><div class="sl"><b>Corpus of ${esc(shortVer(sn.id))}${rel ? ` <span class="muted">· ${rel}</span>` : ""}</b>
      <small>Made on ${esc(sn.host || "?")} · ${num(sn.items ?? 0)} items · ${num(sn.passages ?? 0)} passages · ${(sn.size_kb || 0) >= 1e6 ? ((sn.size_kb || 0) / 1048576).toFixed(1) + " GB" : Math.round((sn.size_kb || 0) / 1024) + " MB"}${cur.id ? ` · this Mac: Corpus of ${esc(shortVer(cur.id))}` : ""}</small></div>
      <div class="sc"><button class="btn" onclick='importSnap(${esc(JSON.stringify(file))})'>Import…</button><button class="btn ib" aria-label="Close" title="Close" onclick="setHTML('snapInspect','')">${icon("x", 12)}</button></div></div>`);
}
/* the snapshot files (.hoopoesnap; older names open too) in the folder Export… writes to, and how the last attempt went.
   A list repeats no labeled button: each row has a small Show in Finder icon (as Safari's Downloads list does). */
function renderSnapFiles(f) {
  const box = $("snapFiles"); if (!box) return; if (!f) { box.textContent = ""; return; }
  S.snapFiles = f;
  // Each file: one ⋯ menu (0.44.41: two icon buttons repeated the rows' Inspect… and Show in Finder)
  const more = (p, partial) => `<button class="more" aria-label="More" title="More" onclick='snapMenu(event, this, ${esc(JSON.stringify(p))}, ${partial ? 1 : 0})'>⋯</button>`;
  // The Show in Finder row: the folder Export… writes to (or the last snapshot's, before one was chosen).
  S.snapDir = f.folder && f.exists ? f.folder : f.last && f.last.file ? f.last.file : "";
  if ($("snapFolder")) $("snapFolder").textContent = f.folder ? (f.exists ? f.folder : f.folder + " (not found: on a drive that isn't connected?)") : S.snapDir ? "Where the last snapshot is." : "No snapshot yet.";
  if ($("btnSnapFolder")) $("btnSnapFolder").disabled = !S.snapDir;
  const mb = b => b >= 1e9 ? (b / 1e9).toFixed(1) + " GB" : Math.round(b / 1e6) + " MB";
  let html = "";
  const fileRow = (name, small, ctl) => `<div class="srow"><div class="sl"><b title="${esc(name)}">${esc(snapName(name))}</b><small>${small}</small></div><div class="sc">${ctl}</div></div>`;
  if (!f.folder) html = f.last && f.last.file ? `<h3 class="sh">Last snapshot</h3><div class="srows">${fileRow(f.last.file.split("/").pop(), esc(f.last.file), more(f.last.file))}</div>`
    : "";   // (the Snapshot folder row above says there is none yet)
  else {
    // The folder is on the Show in Finder row above; each file has Inspect and Show in Finder.
    html = "";
    // The newest .partial file while an export runs is the one being written; any other .partial is left from an
    // export that stopped.
    const writing = S.exporting && f.files[0] && f.files[0].partial ? f.files[0].path : null;
    html += `<h3 class="sh">In the folder</h3>` + (f.files.length ? `<div class="srows">${f.files.map(x => fileRow(x.name,
          x.path === writing ? `being exported · ${mb(x.bytes)} so far`
          : `${x.partial ? '<span class="err">stopped before the end</span> · ' : ""}${mb(x.bytes)} · saved ${esc(fmtFull(x.modified))}`,
          x.path === writing ? "" : more(x.path, x.partial))).join("")}</div>`
      : `<p class="muted">No snapshot file in this folder.</p>`);
  }
  if (f.last && f.last.result !== "ok") {
    const why = f.last.detail ? `: ${esc(f.last.detail)}` : "";
    html += `<div class="err" style="margin-top:8px">The last export ${f.last.result === "cancelled" ? "was cancelled" : "didn't finish"} (${esc(fmtFull(f.last.finished))})${why}.</div>`;
  }
  setHTML(box, html);
}
/* A small menu under a ⋯ button: items [label, fn], "-" a separator. Closes on a click elsewhere or Esc. */
function popMenu(ev, btn, items) {
  ev.stopPropagation();
  const was = S.pop && S.pop.btn === btn; closePop(); if (was) return;
  const m = document.createElement("div"); m.className = "pmenu"; m.setAttribute("role", "menu");
  items.forEach(it => {
    if (it === "-") { m.appendChild(document.createElement("hr")); return; }
    const b = document.createElement("button"); b.setAttribute("role", "menuitem"); b.textContent = it[0]; b.disabled = !!it[2];
    b.onclick = e => { e.stopPropagation(); closePop(); it[1](); }; m.appendChild(b);
  });
  document.body.appendChild(m); btn.classList.add("on");
  const r = btn.getBoundingClientRect();
  m.style.top = (r.bottom + scrollY + 4) + "px"; m.style.left = Math.max(8, r.right + scrollX - m.offsetWidth) + "px";
  S.pop = {m, btn};
}
function closePop() { if (S.pop) { S.pop.m.remove(); S.pop.btn.classList.remove("on"); S.pop = null; } }
document.addEventListener("click", e => { if (S.pop && !S.pop.m.contains(e.target)) closePop(); });
document.addEventListener("keydown", e => { if (e.key === "Escape") closePop(); });
function snapMenu(ev, btn, p, partial) {
  popMenu(ev, btn, [["Inspect…", () => inspectSnap(p), partial], ["Install…", () => importSnap(p), partial], "-", ["Show in Finder", () => revealPath(p)]]);
}
/* "hoopoe-index-20261116-163332-studio-mac.hoopoesnap" → "Corpus of Nov 16, 8:03 PM" */
function snapName(n) { const m = /(\d{8}-\d{6}[^.]*)/.exec(n); return m ? "Corpus of " + shortVer(m[1]) : n.replace(/\.partial$/, ""); }
/* Finder, from the Mac app (a page can't open it itself) */
function revealPath(p) { if (!tell("reveal:" + p)) notice(p, {level: "info", force: true}); }
/* A file or folder chosen in a Mac open panel (shown by the app over this window, so only the panel closes on Cancel). */
S.picks = {};
function pickDone(id, path) { const r = S.picks[id]; delete S.picks[id]; if (r) r(path || null); }

/* what exactly is running, for how long, and a way to stop it (a stuck job otherwise looks like a busy index for days) */
async function showJobs() {
  try {
    const jobs = await api("/api/index/jobs", {quiet: true});
    const running = S.jobRunning;
    // Hoopoe's own update is already shown, with its progress, below: list only what else is running.
    const others = jobs.filter(j => !(j.origin === "hoopoe" || (running && j.origin !== "terminal" && j.origin !== "scheduled")));
    const who = {orphan: "Hoopoe's update, cut off when Hoopoe restarted", scheduled: "Hoopoe's scheduled update", terminal: "Started in Terminal"};
    setHTML("jobsBox", !others.length ? "" : `<div class="card" style="margin-top:10px"><div style="color:var(--warn)">${others.length === 1 ? "Also running on this Mac" : `Also running on this Mac (${others.length})`}</div>` + others.map(j =>
      `<div style="display:flex;gap:10px;align-items:flex-start;margin-top:8px"><div style="flex:1;min-width:0">
          <div class="muted" style="font-size:12px">${esc(who[j.origin] || "")} · for ${esc(fmtElapsed(j.elapsed))}</div>
          <code class="path">${esc(j.short || j.command)}</code>
          <details><summary class="muted" style="cursor:pointer;font-size:12px">Full command</summary><code class="path">${esc(j.command)}</code></details></div>
        <button class="btn" onclick="stopJob(${j.pid})">Stop</button></div>`).join("") + `</div>`);
  } catch (e) {}
}
function fmtElapsed(e) {  // ps etime: [[dd-]hh:]mm:ss
  const m = /^(?:(\d+)-)?(?:(\d+):)?(\d+):(\d+)$/.exec(e || ""); if (!m) return e;
  const d = +(m[1] || 0), h = +(m[2] || 0), min = +m[3];
  return d ? `${d} day${d > 1 ? "s" : ""} ${h} h` : h ? `${h} h ${min} min` : `${min} min`;
}
async function stopJob(pid) {
  if (!confirm("Stop this process?\n\nYou can start an update again from here afterwards.")) return;
  try { await api("/api/index/jobs/stop", {method: "POST", body: JSON.stringify({pid})}); ok("Stopped.", true); setTimeout(loadMaintenance, 1500); } catch (e) { errN(e.message); }
}
/* What's under a checkbox shows while any box that reveals it is ticked (the Debug Bridge token: either tag). */
/* Sections as tabs (0.44.49, settings.html's Tabs): in each block whose sections are small headings over rows, the
   headings become one segmented bar and only the chosen section shows. The choice is kept per block for the session.
   ⌘⇧] and ⌘⇧[ move between tabs, as in macOS. A block with one section keeps no bar. */
function tabify(root) {
  const blocks = new Set([...root.querySelectorAll("h3.sh")].map(h => h.parentElement));
  for (const box of blocks) {
    if (box.querySelector(":scope > .stabs")) continue;
    const heads = [...box.querySelectorAll(":scope > h3.sh")];
    if (heads.length < 2) { heads.forEach(h => h.classList.add("solo")); continue; }
    const key = box.id || box.closest("[data-g]")?.dataset.g || box.closest(".pane")?.id || "x";
    const panels = heads.map(h => {
      const p = document.createElement("div"); p.className = "stab"; p.dataset.t = h.textContent.trim();
      h.before(p); let n = h.nextSibling; p.appendChild(h);
      while (n && !(n.nodeType === 1 && n.matches("h3.sh"))) { const nx = n.nextSibling; p.appendChild(n); n = nx; }
      return p;
    });
    const bar = document.createElement("div"); bar.className = "stabs"; bar.setAttribute("role", "tablist");
    bar.innerHTML = panels.map((p, i) => `<button role="tab" type="button" data-i="${i}">${esc(p.dataset.t)}</button>`).join("");
    panels[0].before(bar);
    const pick = i => { S.tabSel = S.tabSel || {}; S.tabSel[key] = i;
      panels.forEach((p, j) => p.hidden = j !== i);
      bar.querySelectorAll("button").forEach((b, j) => { b.classList.toggle("on", j === i); b.setAttribute("aria-selected", j === i); }); };
    bar.onclick = e => { const b = e.target.closest("button"); if (b) pick(+b.dataset.i); };
    box._pickTab = pick; box._panels = panels;
    pick(Math.min((S.tabSel || {})[key] ?? 0, panels.length - 1));
  }
}
document.addEventListener("keydown", e => {   // ⌘⇧] / ⌘⇧[ : the next or previous tab of the bar on screen
  if (!(e.metaKey && e.shiftKey) || !["]", "[", "}", "{"].includes(e.key)) return;
  const bar = [...document.querySelectorAll(".stabs")].find(b => b.offsetParent); if (!bar) return;
  const box = bar.parentElement, n = box._panels.length, cur = box._panels.findIndex(p => !p.hidden);
  box._pickTab((cur + (e.key === "]" || e.key === "}" ? 1 : -1) + n) % n); e.preventDefault();
});
/* Search's way in: open the tab that holds a setting and flash its row. */
function showSetting(label) {
  const row = [...document.querySelectorAll(".srow")].find(r => (r.querySelector(".sl b, .sl label")?.textContent || "").trim() === label);
  if (!row) return;
  const panel = row.closest(".stab"), box = panel?.parentElement;
  if (box?._pickTab) box._pickTab(box._panels.indexOf(panel));
  row.scrollIntoView({block: "center"}); row.classList.remove("flash"); void row.offsetWidth; row.classList.add("flash");
}

/* What depends on a switch: greyed and disabled while the switch is off, never hidden (the rows below would jump). */
const revealUnder = id => {
  const u = $(id); if (!u) return;
  const on = [...document.querySelectorAll(`input[data-reveals="${id}"]`)].some(x => x.checked);
  u.classList.toggle("off", !on);
  u.querySelectorAll("input,select,textarea,button").forEach(c => { c.disabled = !on || c.dataset.offBySelf === "1"; });
  greyPairs(u);
};
/* A row whose switch has a box beside it (a tag's name): the box is greyed while its own switch is off. Also a
   control marked data-needs="<select id>=<value>" (Tesseract's languages) while that menu says otherwise. */
function greyPairs(root = document) {
  root.querySelectorAll(".srow").forEach(r => {
    const sw = r.querySelector(".sc input[data-yn]"); if (!sw) return;
    const dep = r.closest(".dep.off");
    r.querySelectorAll(".sc input:not([data-yn]), .sc select, .sc textarea").forEach(c => { c.disabled = !sw.checked || !!dep || sw.disabled; });
  });
  root.querySelectorAll("[data-needs]").forEach(c => {
    const [id, v] = c.dataset.needs.split("="), m = $(id);
    const off = !m || m.value !== v || m.disabled;
    c.disabled = off; c.closest(".srow")?.classList.toggle("dim", off);
  });
}
const ST_ICON = {done: "check", failed: "x", warning: "flag", running: "refresh", pending: "history", skipped: "minus", cancelled: "minus"};
/* The job's card is built once per job; each poll then moves the bar, rewrites what changed, and adds the log's new
   lines (staying at the bottom only if you were there): no redraw, no jumping scroll bar, the Log stays as you left it. */
function renderJob(j) {
  S.lastJob = j;
  const box = $("job"); if (!box) return;
  if (!j || j.finished) { setHTML(box, ""); box._job = null; return; }
  const clean = t => t || "";
  if (box._job !== j.id) {
    box._job = j.id; box._h = null; box._lines = [];
    // The whole log so far (0.42.6: the view had only the lines since the page opened, the last 60 at most).
    reloadJobLog(box, j.id, true);
    box.innerHTML = `<div class="card"><div style="display:flex;justify-content:space-between;gap:10px"><b>${esc(j.title)}</b><span class="muted" data-r="state"></span></div>
      <div class="jobbar" data-r="barbox"><div class="bar"><i data-r="bar"></i></div></div>
      <div class="story" data-r="story"></div>
      <details class="jobmore"><summary>Details: every step, and the log</summary>
        <div data-r="stages"></div><pre id="jobtail" class="log" style="margin-top:8px"></pre></details></div>`;
  }
  const r = k => box.querySelector(`[data-r="${k}"]`);
  const p = j.progress || {}, pct = p.pct;
  setHTML(r("state"), j.finished ? `${esc(j.result)} · ${fmtDur(j.finished - j.started)}`
    : `${pct != null ? Math.floor(pct) + "% · " : ""}${p.eta != null ? "about " + fmtDur(p.eta) + " left · " : p.late ? "taking longer than it looked · " : ""}running ${fmtDur(Date.now() / 1000 - j.started)}`);
  r("barbox").style.display = j.finished ? "none" : "";
  r("bar").parentNode.classList.toggle("ind", pct == null);
  r("bar").style.width = (pct || 0) + "%";
  // The account: one sentence per thing a finished step did (steps with nothing to do say nothing), then what it's
  // doing now. A sentence starting "!" needs your attention.
  const hm = t => new Date(t * 1000).toLocaleTimeString([], {hour: "numeric", minute: "2-digit"});
  const said = j.stages.flatMap(s => (s.said || []).map(x => [s.ended, x])).sort((a, b) => a[0] - b[0]);
  setHTML(r("story"), said.map(([t, x]) => `<div><time>${hm(t)}</time><span class="${x[0] === "!" ? "warn" : ""}">${esc(clean(x.replace(/^!/, "")))}</span></div>`).join("")
    + (p.text ? `<div class="now">${said.length ? "<time></time>" : ""}<span>${esc(clean(p.text))}</span></div>` : ""));
  setHTML(r("stages"), j.stages.map(s => `<div class="stage st-${s.status}"><span class="si">${icon(ST_ICON[s.status] || "history", 14)}</span><span>${esc(s.name)}</span><span class="muted">${esc(s.message || "")}</span></div>`).join(""));
  S.lastJobTail = j.tail || [];
  const pre = $("jobtail"), lines = (j.tail || []).map(clean);
  if (pre) {
    const old = box._lines, atBottom = pre.scrollHeight - pre.scrollTop - pre.clientHeight < 8;
    // The tail is a window on the log: find where the new lines start.
    let k = 0; const last = old[old.length - 1];
    if (last !== undefined) {
      const at = lines.lastIndexOf(last);
      if (at < 0) {   // more lines came than the window holds: the whole log again, never a cleared view (0.42.7)
        box._lines = lines; reloadJobLog(box, j.id, atBottom); return;
      }
      k = at + 1;
    }
    const add = lines.slice(k);
    if (add.length) {
      pre.append((pre.textContent ? "\n" : "") + add.join("\n"));
      while (pre.textContent.length > 2000000) pre.textContent = pre.textContent.slice(-1500000);
      if (atBottom) pre.scrollTop = pre.scrollHeight;
    }
    box._lines = lines;
  }
}
/* The running task's whole log so far, from its file: on opening, and whenever more lines came between two looks
   than the live window holds. Where you had scrolled to stays, unless you were at the end. */
function reloadJobLog(box, id, toEnd) {
  fetch(`/api/maintenance/log/${id}`, {headers: {"X-Hoopoe-Token": TOKEN || ""}}).then(r => r.text()).then(t => {
    const pre = $("jobtail"); if (!pre || box._job !== id || !t) return;
    const top = pre.scrollTop;
    pre.textContent = t.trimEnd().split("\n").map(clean).join("\n");
    box._lines = (S.lastJobTail || []).map(clean);
    pre.scrollTop = toEnd ? pre.scrollHeight : top;
  }).catch(() => {});
}
/* Past tasks, newest first: one row each (what, when, how it ended, how long); open a row for its steps and its log.
   Rows stay open across refreshes (only a new run adds a row). */
function renderHistory(h) {
  S.lastHistory = h;
  renderCards();
  const box = $("hist"); if (!box) return;
  if (!h || !h.length) { box.textContent = "No tasks yet."; box._ids = ""; return; }
  const ids = h.map(r => r.id).join();
  if (box._ids === ids) return;
  const open = new Set([...box.querySelectorAll("details[open]")].map(d => d.dataset.id));
  box._ids = ids;
  const word = {ok: "done", warnings: "done, with warnings", cancelled: "cancelled", paused: "paused", failed: "failed"};
  setHTML(box, h.map(r => `<details class="run" data-id="${esc(r.id)}" ${open.has(r.id) ? "open" : ""} ontoggle="if (this.open) loadRunLog(this)">
      <summary><span class="rt">${esc(r.title)}</span><span class="muted">${fmtFull(r.started)}${r.finished ? " · " + fmtDur(r.finished - r.started) : ""}</span>
        <span class="pill ${r.result === "ok" ? "" : r.result === "warnings" || r.result === "paused" || r.result === "cancelled" ? "warn" : "err"}">${esc(word[r.result] || r.result || "")}</span></summary>
      <div class="runbody">${(r.stages || []).map(s => `<div class="stage st-${s.status}"><span class="si">${icon(ST_ICON[s.status] || "history", 14)}</span><span>${esc(s.name)}</span><span class="muted">${esc((s.message || "").replace(/corpus-query/g, "hoopoe"))}</span></div>`).join("")}
        <pre class="log">Reading the log…</pre></div></details>`).join(""));
  box.querySelectorAll("details[open]").forEach(loadRunLog);
}
async function loadRunLog(d) {
  const pre = d.querySelector("pre"); if (d._loaded) return; d._loaded = true;
  try {
    const r = await fetch(`/api/maintenance/log/${d.dataset.id}`, {headers: {"X-Hoopoe-Token": TOKEN || ""}});
    pre.textContent = (await r.text()) || "This task left no log.";
  } catch (e) { pre.textContent = e.message; d._loaded = false; }
}
/* Shows a part's settings (the part chosen in the app's sidebar). */
/* The Mac app's Corpus: another part, in this same page (0.44.20: the page was loaded again for each, and the whole
   pane went blank and came back). What was unfolded in the part left is folded again. */
function setPart(p) {
  const n = p[0].toUpperCase() + p.slice(1);
  if (!document.querySelector(`#slist .ipanel[data-g="${n}"]`)) return;
  S.part = p; document.body.dataset.part = p; paneHead();
  document.querySelectorAll("#slist details[open]").forEach(d => d.open = false);
  const rp = $("repeatPop"); if (rp) rp.hidden = true;
  document.querySelectorAll("#slist .open").forEach(e => e.classList.remove("open"));
  openCard(n);
  document.scrollingElement.scrollTop = 0;
}
function openCard(n) {
  S.openCard = n;
  document.querySelectorAll("#slist .ipanel").forEach(p => p.hidden = p.dataset.g !== n);
  const p = n && document.querySelector(`#slist .ipanel[data-g="${n}"]`);
  if (p) fitPaths(p);   // the page stays where it is: no scrolling to the panel
}
/* The summary's second line: what the index holds; while a task runs, how far it has got, and a bar. */
function renderCards() {   // (the name from the Overview's cards, 0.40–0.43: now the summary's second line)
  const box = $("idxFacts"); if (!box) return;
  if (!S.lastSnap) { setHTML(box, ""); return; }
  const s = S.lastSnap || {}, i = s.index || {}, v = S.idxVals || {}, j = S.jobRunning && S.lastJob, p = j && j.progress || {};
  const gb = b => b == null ? "" : b >= 1e9 ? (b / 1e9).toFixed(1) + " GB" : Math.round(b / 1e6) + " MB";
  const sites = (v.web || "").split(";").filter(x => x.trim()).length;
  const oq = s.ocr && s.ocr.quality;
  const facts = [i.items != null ? `${num(i.items)} items` : "", i.notes ? (i.notes.notes != null ? `${num(i.notes.notes)} notes` : "") : "no notebooks",   // a count not known: left out (0.44.41)
    i.web && i.web.pages ? `${num(i.web.pages)} web pages` : sites ? "websites at the next update" : "no websites",
    s.size ? gb(s.size) : "", oq && oq.median != null ? `text quality ${oq.median}%` : ""].filter(Boolean).join(" · ");
  if (j || ($("ixCard") && $("ixCard").dataset.state === "pause")) return ixControls();   // the card's second line says how far
  setHTML(box, facts || "&nbsp;");   // (unchanged: left alone)
}
async function startUpdate() {
  try { await api("/api/maintenance/update", {method: "POST", body: updateBody(), quiet: true});
    if (S.settingsTab === "index") loadMaintenance(); watchJob(); }
  catch (e) { errN(e.message); }
}
/* While a task runs, the Corpus follows it. Its progress and its milestones (every 10%, each step done) are
   the Mac app's to announce, in its own window and its status bar. */
let watching = false;
async function watchJob() {
  if (watching) return; watching = true;
  while (true) {
    let d; try { d = await api("/api/maintenance/job", {quiet: true}); } catch (e) { break; }
    const j = d.job; if (!j) break;
    if (S.screen === "settings" && S.settingsTab === "index") renderJob(j);
    if (j.finished) { S.askedFailed = false; S.failedCount = null; if (S.settingsTab === "index") loadMaintenance(); break; }
    await new Promise(r => setTimeout(r, 1000));
  }
  watching = false;
}
async function pauseJob() {
  await once("pauseJob", "btnUpdate", async () => {
    try { await api("/api/maintenance/pause", {method: "POST", quiet: true}); notice("Pausing: the update stops after what it's doing now…"); loadMaintenance(); }
    catch (e) { errN(e.message); }
  });
}
/* A stopped update (paused, interrupted by a restart, or failed): the card says where it got to; its play continues
   it, start over checks every file again, stop drops it (0.44.24: a box of its own with three more buttons). */
function renderStopped(u) { const b = $("stopped"); if (b) { b.hidden = true; b.innerHTML = ""; } }

/* The card's controls and its lines, from what is known now (before the first answer: all there, dimmed). */
function ixControls() {
  const card = $("ixCard"); if (!card) return;
  const j = S.jobRunning && S.lastJob, u = S.unfinished, known = S.lastSnap !== undefined;
  const st = !known ? "loading" : j ? (j.kind === "update" ? "run" : "task") : u ? "pause" : "idle";
  card.dataset.state = st;
  const up = $("btnUpdate"), stop = $("btnCancel"), reset = $("btnReset");
  up.disabled = st === "loading" || st === "task" || (st === "idle" && !!S.idxBusy);
  up.classList.toggle("on", st === "run");
  const upTip = st === "run" ? "Pause the update (it carries on from there later)" : st === "pause" ? "Continue the update" : "Update now";
  up.title = upTip; up.setAttribute("aria-label", upTip);
  stop.disabled = !(st === "run" || st === "task" || st === "pause");
  const stopTip = st === "pause" ? "Drop the paused update" : st === "task" ? "Stop the task" : "Stop the update";
  stop.title = stopTip; stop.setAttribute("aria-label", stopTip);
  reset.disabled = st !== "pause";
  // what the second line says, and the bar
  const p = (j && j.progress) || {}, bar = $("ixBar");
  const pct = st === "run" || st === "task" ? p.pct : st === "pause" ? u.pct : null;
  bar.classList.toggle("on", st === "run" || st === "task" || st === "pause");
  bar.classList.toggle("paused", st === "pause");
  bar.firstElementChild.style.width = (pct || 0) + "%";
  const when = t => new Date(t * 1000).toLocaleString([], {month: "short", day: "numeric", hour: "numeric", minute: "2-digit"});
  const day = t => { const d = new Date(t * 1000), n = new Date(), y = new Date(n); y.setDate(n.getDate() - 1);
    const hm = d.toLocaleTimeString([], {hour: "numeric", minute: "2-digit"});
    return d.toDateString() === n.toDateString() ? `today at ${hm}` : d.toDateString() === y.toDateString() ? `yesterday at ${hm}`
      : `${d.toLocaleDateString([], {month: "short", day: "numeric"})} at ${hm}`; };
  const lastLine = S.lastDone ? `Last update ${day(S.lastDone.finished)}` : known ? "No update yet" : "";
  setHTML("ixLast", lastLine);
  if (st === "run" || st === "task") {
    setHTML("idxFacts", `<span class="ink">${j.kind === "update" ? "" : esc(j.title) + " · "}${pct != null ? Math.floor(pct) + "%" : "Starting"}${p.eta != null ? ` · about ${fmtDur(p.eta)} left` : ""}</span>`);
  } else if (st === "pause") {
    const how = {paused: "Paused", interrupted: "Stopped when Hoopoe or the Mac shut down", failed: "Stopped by an error"}[u.state] || "Stopped";
    setHTML("idxFacts", `<span class="ink">${how}${u.pct != null ? ` at ${Math.floor(u.pct)}%` : ""}${u.at ? ` · ${esc(when(u.at))}` : ""}</span>`);
  } else renderCards();
}
/* The big button: update now, pause the update running, or continue the one paused. */
function ixPlay() {
  const st = $("ixCard").dataset.state;
  if (st === "run") return pauseJob();
  if (st === "pause") return continueUpdate();
  if (st === "idle") return run("index.update");
}

async function continueUpdate() {
  await once("continue", null, async () => {
    try { await api("/api/maintenance/resume", {method: "POST", quiet: true}); loadMaintenance(); } catch (e) { errN(e.message); }
  });
}
async function startOver() {
  if (!confirm("Start the update over?\n\nEvery file is compared again; items already indexed stay indexed.")) return;
  await once("startOver", null, async () => {
    try { await api("/api/maintenance/update", {method: "POST", body: updateBody(), quiet: true}); loadMaintenance(); }
    catch (e) { errN(e.message); }
  });
}
async function cancelJob() {
  const stopped = $("ixCard") && $("ixCard").dataset.state === "pause";
  if (!confirm(stopped ? "Drop the stopped update?\n\nThe Corpus keeps what it already did; the next update compares every file again."
                       : "Stop the running task?\n\nThe Corpus keeps what it already did. To carry on later from here, use Pause instead.")) return;
  try { await api("/api/maintenance/cancel", {method: "POST", quiet: true}); notice("Cancelling…", {level: "warn"}); } catch (e) { errN(e.message); }
}
async function pickPath(kind, ask, start = "") {
  // In the Mac app: its own open panel, attached to this window (starting in `start` when given).
  const id = Math.random().toString(36).slice(2);
  const p = new Promise(r => { S.picks[id] = r; });
  if (tell(`pick:${kind}:${id}` + (start ? ":" + start : ""))) return p;
  delete S.picks[id];
  try { return (await api("/api/pick", {method: "POST", body: JSON.stringify({kind})})).path; }
  catch (e) { if (e.status === 501) return prompt(ask); errN(e.message); return null; }
}
/* Export…: the folder is asked each time, starting where the last export went. */
async function exportSnap() {
  const dest = await pickPath("folder", "Folder to write the snapshot to (full path):", S.prefs.snapshot_dir || ""); if (!dest) return;
  S.prefs.snapshot_dir = dest;
  api("/api/ui", {method: "POST", body: JSON.stringify({key: "snapshot_dir", value: dest}), quiet: true}).catch(() => {});
  try { await api("/api/snapshot/export", {method: "POST", body: JSON.stringify({path: dest}), quiet: true}); watchJob(); if (S.settingsTab === "index") loadMaintenance();
    } catch (e) { errN(e.message); }
}
async function importSnap(file) {
  file = typeof file === "string" ? file : await pickPath("file", "Snapshot file to import (full path to the .hoopoesnap file):"); if (!file) return;
  let info;
  try { info = await api("/api/snapshot/inspect", {method: "POST", body: JSON.stringify({path: file})}); } catch (e) { return errN(e.message); }
  if (info.error) return errN(info.error);
  const sn = info.snapshot, cur = info.current || {};
  const what = `Snapshot of ${shortVer(sn.id)}, made on ${sn.host}\n${sn.items ?? "?"} items, ${sn.passages ?? "?"} passages, ${Math.round((sn.size_kb || 0) / 1024)} MB\n\nThis Mac: ${cur.id ? "Corpus of " + shortVer(cur.id) : "no version yet"}`;
  let force = false;
  if (info.relation === "older") { if (!confirm(`Install an older snapshot?\n\nThis snapshot is older than this Mac's index.\n\n${what}\n\nInstalling it replaces the newer version, which is kept for rollback.`)) return; force = true; }
  else if (info.relation === "same") { if (!confirm(`Reinstall this snapshot?\n\nThis Mac already has this version.\n\n${what}`)) return; force = true; }
  else if (!confirm(`Install this snapshot?\n\n${what}\n\nThis Mac's current version is kept for rollback.`)) return;
  try { await api("/api/snapshot/import", {method: "POST", body: JSON.stringify({path: file, force}), quiet: true}); watchJob(); if (S.settingsTab === "index") loadMaintenance();
    } catch (e) { errN(e.message); }
}

/* ---------- activity ---------- */
function techLine(e) {
  const skip = new Set(["t", "kind", "level", "msg", "trace"]);
  return Object.entries(e).filter(([k]) => !skip.has(k)).map(([k, v]) => `${k}=${typeof v === "object" ? JSON.stringify(v) : v}`).join(" ").slice(0, 300);
}
/* Events, or with Hoopoe's technical steps too (the switch over the list) */
function setActTech(on) { S.actTech = on; $("actEvents").classList.toggle("on", !on); $("actAll").classList.toggle("on", on);
  $("actEvents").setAttribute("aria-checked", !on); $("actAll").setAttribute("aria-checked", on); loadActivity(); }
async function loadActivity() {
  try {
    const d = await api(`/api/activity?limit=500&technical=${!!S.actTech}`);
    $("actlist").innerHTML = d.events.map(e => `<div class="act lv-${esc(e.level || "info")}"><span class="muted">${esc(fmtFull(e.t))}</span><span class="lv"></span>
      <span dir="auto">${e.msg ? esc(e.msg) : ""}${S.actTech ? `<div class="tech">${esc(e.kind)} ${esc(techLine(e))}</div>${e.trace ? `<details class="trace"><summary>Traceback</summary><pre>${esc(e.trace)}</pre></details>` : ""}` : ""}</span></div>`).join("") || `<p class="muted">Nothing yet.</p>`;
  } catch (e) { $("actlist").innerHTML = `<p class="err">${esc(e.message)}</p>`; }
}

/* ---------- feedback ---------- */
function openFeedback() {
  S.fbBack = S.screen === "settings" ? S.settingsTab : null;   // from Feedback Reports: back there; else the window closes
  $("fbText").value = ""; showView("fbView"); $("fbText").focus(); clog("feedback.open");
}
function fbCancel() { if (S.fbBack) showSettings(S.fbBack); else cxCancel(); }
// ↵ in the new voice's name creates it (when there's something to create).
$("fbText").addEventListener("keydown", e => { if (e.key === "Enter" && (e.metaKey || e.ctrlKey)) { e.preventDefault(); sendFeedback(); } });
function viewState() {
  return {screen: "the Mac app · " + (S.embedKind || ""), modals: S.modals.map(m => m.id), window: [innerWidth, innerHeight], user_agent: navigator.userAgent};
}
function sendFeedback() { return once("sendFeedback", null, sendFeedbackNow); }
async function sendFeedbackNow() {
  const text = $("fbText").value.trim(); if (!text) return $("fbText").focus();
  try { await api("/api/feedback", {method: "POST", body: JSON.stringify({text, client_log: LOG, view: viewState()})});
    $("fbText").value = "";
    notice("Saved, with the app's logs. Find it under Help → Feedback Reports.", {level: "ok", important: true});
    if (S.fbBack) { showSettings(S.fbBack); loadFeedback(); }
    else setTimeout(cxCancel, 1400);   // a moment to read the notice before the window closes
  }
  catch (e) { errN(e.message); }
}
async function loadFeedback() {
  try { const l = await api("/api/feedback", {quiet: true});
    $("fblist").innerHTML = l.length ? l.map(f => `<label class="fbr"><input type="checkbox" class="fbsel" value="${esc(f.id)}"><span><span class="muted" style="font-size:11.5px">${esc(f.heading)}${f.logs ? " · logs attached" : ""}</span><br><span dir="auto">${esc(f.text)}</span></span></label>`).join("") : `<p class="muted">No reports yet.</p>`;
    $("fbAll").checked = false; fbButtons(); }
  catch (e) { $("fblist").innerHTML = `<p class="err">${esc(e.message)}</p>`; }
}
const fbChosen = () => [...document.querySelectorAll(".fbsel:checked")].map(x => x.value);
function fbButtons() { const n = fbChosen().length; $("fbExport").disabled = $("fbDelete").disabled = !n; $("fbExport").lastChild.textContent = n ? `Export ${n} Report${n === 1 ? "" : "s"}` : "Export Selected"; }
$("fblist").addEventListener("change", fbButtons);
$("fbAll").addEventListener("change", () => { document.querySelectorAll(".fbsel").forEach(x => x.checked = $("fbAll").checked); fbButtons(); });
async function exportFeedback() {
  try { const r = await api("/api/feedback/export", {method: "POST", body: JSON.stringify({ids: fbChosen(), logs: $("fbLogs").checked})});
    notice(`${r.entries} report${r.entries === 1 ? "" : "s"} exported: ${r.zip}`, {level: "ok", important: true}); tell("reveal:" + r.zip); } catch (e) { errN(e.message); }
}
async function deleteFeedback() {
  const ids = fbChosen(); if (!ids.length || !confirm(`Delete ${ids.length} report${ids.length === 1 ? "" : "s"}?\n\nTheir logs are deleted with them.`)) return;
  try { const r = await api("/api/feedback/delete", {method: "POST", body: JSON.stringify({ids})}); ok(`${r.deleted} report${r.deleted === 1 ? "" : "s"} deleted.`, true); loadFeedback(); } catch (e) { errN(e.message); }
}

/* ---------- Help → How Hoopoe Works (0.44.44): the parts; when you ask; when the Corpus updates ---------- */
const HW_PARTS = {
  app: ["The Mac app", "Everything you see: your conversations, the sidebar's spaces (Conversations, Configure, the Corpus) and the status line at its foot. Settings and the Corpus's pages come from the server and are shown inside the app.", "Hoopoe in /Applications."],
  server: ["The server", "Hoopoe's engine: a Python program that runs on this Mac only and answers only it. The app starts it when it opens and stops it when it quits. It keeps your conversations, scopes, skills and voices, prepares each question for the AI model, and runs its searches.", "~/.local/share/hoopoe · log: ~/Library/Logs/Hoopoe-server.log"],
  claude: ["The AI model", "Writes the answers, through your signed-in Claude Code and your Claude plan. The AI model never sees your library whole: it asks the server to search and read, and gets back only the passages found.", "In the status line: the spark. When the sign-in lapses, Hoopoe asks you to sign in again."],
  records: ["Records", "Your conversations, scopes and memory. Each change is a small file in iCloud Drive, so your other Mac gets it; each Mac keeps its own cache to read them fast. Update starts by fetching what the other Mac wrote.", "iCloud Drive › Hoopoe · cache: ~/Library/Application Support/Hoopoe"],
  corpus: ["The Corpus", "Everything Hoopoe can search: your library's items, your notebooks and the websites you list, cut into passages, each stored with its meaning (an embedding) so a search can find it by sense, not only by its words. It stays on this Mac. Saved whole to a file, it is a snapshot.", "The Corpus space: Sources, Snapshots, Log."],
  copy: ["Hoopoe's copy", "What every search reads: an instant clone of the working copy, swapped in when an update finishes, so an update never gets in the way of a search.", "~/.local/share/hoopoe/index/read-index"],
  working: ["The working copy", "What Update writes to: it reads new and changed items, cuts their text into passages and stores each with its meaning.", "~/.config/zotero-mcp (your library) · ~/.config/hoopoe/index (your notebooks)"],
  models: ["Models on this Mac", "Ollama turns passages and questions into meanings (bge-m3 by default). If you turn it on, a second model, the reranker, rereads what a search found and keeps the best.", "Settings → Corpus → Search."],
  zotero: ["Your library", "Your library: items with their PDFs, EPUBs and other files. Update reads them through your library app's connection for other apps (in Zotero: Settings → Advanced → Allow other applications), so it must be open. Hoopoe writes its tags back through Zotero's Debug Bridge plugin.", "The Corpus → Sources; tags in Settings → Corpus."],
  obsidian: ["Your notebooks", "Your notebooks, read through your notebook app's command line (in Obsidian: Settings → General → Command line interface; it must be running). The AI model can also open a whole note when it needs one.", "The Corpus → Sources → Notebooks."],
  websites: ["Websites", "The sites you list, read into the Corpus like your library.", "The Corpus → Sources → Websites."],
  folder: ["A folder", "A folder of files that a scope can include. It isn't in the Corpus: the server searches it by its words when you ask, and the AI model can read a file from it.", "Configure → Scopes → Folder."],
};
const HW_FLOWS = {
  ask: [
    ["You ask a question in a conversation.", ["app"], ["app-server"]],
    ["The server adds what the conversation draws on (its scope), your principles, any skill or voice, and sends it all to the AI model.", ["server", "claude"], ["server-claude"]],
    ["The AI model asks the server to search, as often as it needs.", ["claude", "server"], ["claude-server"]],
    ["The server searches Hoopoe's copy of the Corpus by meaning: Ollama turns the question into one, the reranker can reorder what comes back. A folder in the scope is searched by its words.", ["server", "copy", "models", "folder"], ["server-copy", "folder-server"]],
    ["The AI model reads the pages it needs and writes the answer, citing each source.", ["claude", "server"], ["claude-server", "server-claude"]],
    ["The answer appears as it's written, and the conversation is saved as records, for your other Mac too.", ["app", "records"], ["app-server", "server-records"]],
  ],
  update: [
    ["Fetch what your other Mac wrote: its conversations, scopes and memory.", ["records", "server"], ["server-records"]],
    ["Fix the EPUBs your library can't open, and read the text of scanned PDFs (OCR).", ["zotero"], []],
    ["Read new and changed items, your notebooks and the websites you list into the working copy; Ollama stores each passage's meaning.", ["zotero", "obsidian", "websites", "working", "models"], ["sources-working", "models-working"]],
    ["Compact the working copy if enough of it is deleted passages.", ["working"], []],
    ["Swap the working copy in as Hoopoe's copy: from now on, searches read the new one.", ["working", "copy"], ["working-copy"]],
    ["Tag items in your library (no attachment, poor text, what your notebooks cite), refresh scopes, and check that all is well.", ["zotero", "server"], []],
  ],
};
let hwCur = null, hwMode = "";
const hwParts = () => document.querySelectorAll("#dia .part, #dia .grp");
function hwShow(p) {
  hwCur = p;
  document.querySelectorAll("#dia .part").forEach(g => g.classList.toggle("sel", g.dataset.part === p));
  if (hwMode) return;
  const [t, d, w] = HW_PARTS[p];
  $("hwPanel").innerHTML = `<h3>${t}</h3><p>${d}</p><p class="where">${w}</p>`;
}
function hwLight(ps, as) {
  hwParts().forEach(g => { const on = ps.includes(g.dataset.part); g.classList.toggle("on", on && g.classList.contains("part")); g.classList.toggle("dim", !!ps.length && !on && g.classList.contains("part")); });
  document.querySelectorAll("#dia .ar").forEach(a => { const on = as.includes(a.dataset.a); a.classList.toggle("on", on); a.classList.toggle("dim", !!ps.length && !on);
    ["marker-start", "marker-end"].forEach(m => { if (a.getAttribute(m)) a.setAttribute(m, on ? "url(#ahOn)" : "url(#ah)"); }); });
}
function hwBadges(steps, only) {
  const g = $("badges"); g.innerHTML = "";
  if (!steps) return;
  const seen = {};
  steps.forEach(([, ps], i) => {
    if (only != null && only !== i) return;
    const p = ps[0], r = document.querySelector(`#dia .part[data-part="${p}"] rect`); if (!r) return;
    const k = p + (seen[p] = (seen[p] || 0) + 1);
    const x = +r.getAttribute("x") + 4 + (seen[p] - 1) * 22, y = +r.getAttribute("y") + 4;
    g.insertAdjacentHTML("beforeend", `<g class="badge"><circle cx="${x}" cy="${y}" r="9"/><text x="${x}" y="${y + 4}">${i + 1}</text></g>`);
  });
}
function hwFlow(f) {
  hwMode = f;
  document.querySelectorAll(".hwtabs .cxpill").forEach(b => b.classList.toggle("on", b.dataset.flow === f));
  if (!f) { hwLight([], []); hwBadges(null); hwShow(hwCur || "server"); return; }
  const steps = HW_FLOWS[f];
  hwLight([...new Set(steps.flatMap(s => s[1]))], [...new Set(steps.flatMap(s => s[2]))]); hwBadges(steps);
  document.querySelectorAll("#dia .part").forEach(g => g.classList.remove("sel"));
  $("hwPanel").innerHTML = `<h3>${f === "ask" ? "When you ask" : "When the Corpus updates"}</h3>
    <ol>${steps.map(([t], i) => `<li data-i="${i}">${t}</li>`).join("")}</ol>
    <p class="hint" style="margin-top:8px">Point at a step to see its parts.${f === "update" ? " Each step is a line in the Corpus → Log." : ""}</p>`;
  $("hwPanel").querySelectorAll("li").forEach(li => {
    li.onmouseenter = () => { const s = steps[+li.dataset.i]; hwLight(s[1], s[2]); hwBadges(steps, +li.dataset.i); li.classList.add("on"); };
    li.onmouseleave = () => { hwLight([...new Set(steps.flatMap(s => s[1]))], [...new Set(steps.flatMap(s => s[2]))]); hwBadges(steps); li.classList.remove("on"); };
  });
}
function hwInit() {
 document.querySelectorAll("#dia .part, #dia .grp").forEach(g => {
  g.addEventListener("click", () => { if (hwMode) hwFlow(""); hwShow(g.dataset.part); });
  g.addEventListener("keydown", e => { if (e.key === "Enter" || e.key === " ") { e.preventDefault(); if (hwMode) hwFlow(""); hwShow(g.dataset.part); } });
});
}

/* =====================================================================
   start
   ===================================================================== */
(async () => {
  clog("app.load", {ua: navigator.userAgent});
  registerCommands(); iconize(); paintKeys();
  try { S.prefs = await api("/api/ui", {quiet: true}); } catch (e) { S.prefs = {}; }
  try {
    const a = await api("/api/appearance", {quiet: true});
    applyAccent(a.accent); applyFont(a.font, a.font_size, a.response_font, a.margins); $("prefSpacing").value = a.line_spacing || "airy"; applyTheme(a.theme); applyCiteColor(a.cite_color);
    $("prefEliFont").value = a.eli_font || "helvetica";
    $("prefQFont").value = a.question_font || "newyork";
    S.iconStyle = a.icon_style; renderIconChoices();
    applyPalette(a.palette); $("prefPalette").value = a.palette || "grey"; $("prefCiteStyle").value = a.cite_style || "sidenotes"; $("prefUsageFrom").value = String(a.usage_from ?? 75);
    $("prefNotices").value = a.notice_position || "top-right";
  } catch (e) { applyAccent(S.accent); }
  await Promise.all([loadVoices(), loadContexts()]);
  // Which page: ?embed=settings&tab=<pane> | feedback[&new=1] | voice&id=… | context&id=… | newcontext | howitworks
  const Q = new URLSearchParams(location.search), embed = S.embedKind = Q.get("embed") || "settings", id = Q.get("id");
  S.appVersion = Q.get("app") || "";   // the Mac app's version, which the app adds to the address
  const typing = () => { const a = document.activeElement; return !!a && a.matches("input:not([type=radio]):not([type=checkbox]), textarea, select, [contenteditable=true]"); };
  addEventListener("focusin", () => tell(typing() ? "typing" : "idle"));
  addEventListener("focusout", () => setTimeout(() => tell(typing() ? "typing" : "idle"), 0));
  // Esc, with no sheet open on the page, takes the Mac app back to where you were.
  addEventListener("keydown", e => {
    if (e.key !== "Escape" || S.modals.length || e.defaultPrevented) return;
    tell("close");
  });
  // The Corpus space: the app shows one part of the index page at a time (?part=sources|snapshots|log), chosen in its
  // sidebar; Settings → Corpus is the same page's settings part (?part=settings).
  S.part = Q.get("part") || (Q.get("tab") === "index" ? "sources" : "");
  if (S.part) document.body.dataset.part = S.part;
  if (embed === "settings") { showSettings(Q.get("tab") || "appearance"); watchJob(); if (Q.get("find")) setTimeout(() => showSetting(Q.get("find")), 60); }
  else if (embed === "log") showSettings("activity");   // Help → Activity Log
  else if (embed === "feedback") { if (Q.get("new")) openFeedback(); else showSettings("feedback"); }
  else if (embed === "howitworks") { showView("hwView"); hwInit(); hwFlow(""); }
  else if (embed === "voice" && id) openVoice(id);
  else if (embed === "context" && id) openCtxView(id);
  else if (embed === "newcontext") openCtxView("new");
  else if (embed === "newconv") openNewConv(Q.get("voice") || "", Q.get("context") || "");
  else if (embed === "configure") openConfigure(Q.get("section") || "principles", (Q.get("open") || "").split("~")[0]);
  S.embedReady = true;   // from here on, a sheet closing over nothing means "go back" in the Mac app
  if (Q.get("panel")) document.body.classList.add("inpanel");   // shown in a window of its own over the app (a form)
  requestAnimationFrame(() => document.body.classList.add("ready"));
})();

/* =====================================================================
   Configure (0.44): a section's items as cards that open in place, one at a time (Configure → Principles, Skills,
   Contexts, Voices). A closed card: its name and a line of what it is. Open: its name editable where it stood, and
   everything about it under it; the one open before closes. Principles carry a grip to drag them into another order
   (their rank is what weighs them). Changes save as they're made. The app's sidebar lists the sections, with + for a
   new one (it asks for this page with open=new); the page tells the app which card is open (cfgopen).
   ===================================================================== */
const CFG = {
  principles: {title: "Principles", one: "principle", empty: "No principles yet."},
  skills: {title: "Skills", one: "skill", empty: "No skills yet."},
  contexts: {title: "Scopes", one: "scope", empty: "No scopes yet."},
  voices: {title: "Voices", one: "voice", empty: "No voices yet."},
};
/* How much slower than usual Hoopoe's motions are, as --slow in app.css and Motion.slow in the Mac app (0.44.59). */
const SLOW = matchMedia("(prefers-reduced-motion: reduce)").matches ? .01 : 2.5;
const GRIP = `<svg viewBox="0 0 8 14" width="8" height="14" aria-hidden="true"><circle cx="2" cy="2" r="1.2"/><circle cx="6" cy="2" r="1.2"/><circle cx="2" cy="7" r="1.2"/><circle cx="6" cy="7" r="1.2"/><circle cx="2" cy="12" r="1.2"/><circle cx="6" cy="12" r="1.2"/></svg>`;
const SKILL_NEW = "---\nname: \ndescription: When these instructions apply\n---\n\n# Instructions\n\n- ";
// Its description; with none, the first line of its body that isn't front matter or a heading (0.44.44)
const skillDesc = b => ((b || "").match(/^description:\s*(.+)$/m) || [])[1]
  || ((b || "").replace(/^---[\s\S]*?\n---\s*\n/, "").split("\n").map(l => l.trim()).find(l => l && !l.startsWith("#")) || "").slice(0, 160);
async function openConfigure(section, openId) {
  if (!CFG[section]) section = "principles";
  S.cfg = {section, open: null, list: [], inCard: false};
  showView("cfgView");
  $("cfgTools").innerHTML = "";
  await cfgLoad();
  cfgDraw();
  // under the list, drawn with it so it never moves: a new one; for skills, Import… too (a .md dropped on the page also imports)
  $("cfgTools").innerHTML = `<button class="cfgnew" onclick="cfgNew()">${icon("plus", 14)}New ${CFG[section].one}</button>`
    + (section === "skills" ? `<button class="btn" onclick="$('cfgFile').click()">${icon("download", 14)}Import…</button><input type="file" id="cfgFile" accept=".md,text/markdown" multiple hidden onchange="cfgImport(this.files);this.value=''">` : "");
  if (openId === "new") cfgNew(); else if (openId) cfgOpen(openId);
}
async function cfgLoad() {
  const s = S.cfg.section;
  try {
    if (s === "principles") S.cfg.list = await api("/api/principles", {quiet: true});
    else if (s === "skills") S.cfg.list = await api("/api/prompts", {quiet: true});
    else if (s === "voices") S.cfg.list = await api("/api/voices", {quiet: true});
    else {
      await loadContexts(); S.cfg.list = (S.wss || []).map(w => ({id: w.id, name: w.title}));
    }
  } catch (e) { $("cfgCards").innerHTML = `<p class="err">${esc(e.message)}</p>`; }
}
const cfgName = x => x.name || x.title || "";
const cfgCard = id => [...document.querySelectorAll(".cfgcard")].find(c => c.dataset.id === id);
function cfgHead(x, open) {
  const lead = S.cfg.section === "principles" ? `<span class="cfggrip" title="Drag to change its rank">${GRIP}</span><span class="cfgrk"></span>` : "";
  const name = open ? `<input class="cfgname" id="cfgName" value="${esc(cfgName(x))}" spellcheck="false" placeholder="Name">`
                    : `<span class="cfgnm">${esc(cfgName(x)) || `<span class="muted">Untitled</span>`}</span>`;
  return `${lead}${name}<span class="cfgchev" title="${open ? "Close" : "Open"}">›</span>`;
}
const cfgRanks = () => document.querySelectorAll(".cfgrk").forEach((r, i) => { r.textContent = i + 1; });
const cfgCardHTML = x => `<div class="cfgcard" data-id="${esc(x.id)}"><div class="cfghd">${cfgHead(x, false)}</div><div class="cfgfold"><div></div></div></div>`;
/* The list, every card closed. */
function cfgDraw() {
  cfgPark(); S.cfg.open = null;
  const {section, list} = S.cfg, box = $("cfgCards");
  box.dataset.s = section; box.classList.remove("has");
  box.innerHTML = list.length ? list.map(cfgCardHTML).join("") : `<p class="muted cfgempty">${CFG[section].empty}</p>`;
  cfgRanks();
}
$("cfgCards").addEventListener("click", e => {
  const h = e.target.closest(".cfghd"); if (!h || e.target.closest(".cfggrip") || e.target.matches("input")) return;
  const id = h.parentNode.dataset.id;
  if (id !== S.cfg.open) cfgOpen(id); else if (e.target.closest(".cfgchev")) cfgClose();   // an open card's header is its name; the arrow closes it
});
/* Opening one closes the other, both moving at once; the row clicked stays where it is on screen. */
let cfgTurn = 0;
async function cfgOpen(id) {
  const x = S.cfg.list.find(y => y.id === id), card = cfgCard(id);
  if (!x || !card || S.cfg.open === id) return;
  const turn = ++cfgTurn, top = card.getBoundingClientRect().top;
  cfgClose(true);
  S.cfg.open = id;
  card.querySelector(".cfghd").innerHTML = cfgHead(x, true); cfgRanks();
  card.querySelector(".cfgfold > div").innerHTML = `<div class="cfgbd" id="cfgBody"></div>`;
  const focus = await cfgBody(x);
  if (turn !== cfgTurn || !card.isConnected) return;   // another was opened meanwhile
  card.querySelectorAll("textarea").forEach(cfgGrow);
  $("cfgCards").classList.add("has"); card.classList.add("open");
  setTimeout(() => { if (turn === cfgTurn && S.cfg.open === card.dataset.id) card.classList.add("still"); }, 300 * SLOW);
  if (focus) { focus.focus({preventScroll: true}); if (focus === $("cfgName")) focus.select(); else focus.setSelectionRange(focus.value.length, focus.value.length); }
  const view = $("cfgView").parentElement.scrollHeight > $("cfgView").parentElement.clientHeight ? $("cfgView").parentElement : $("cfgView"), t0 = performance.now();
  (function hold(t) {
    if (turn !== cfgTurn || !card.isConnected) return;
    view.scrollTop += card.getBoundingClientRect().top - top;
    if (t - t0 < 320 * SLOW) return requestAnimationFrame(hold);
    if (card.getBoundingClientRect().bottom > innerHeight) card.scrollIntoView({block: "nearest", behavior: "smooth"});
  })(t0);
}
/* Closing: what was being typed is saved first; a copy of the body folds away, since a scope's or a voice's own page is
   shared by its cards and may be opening in the next one. */
function cfgClose(next) {
  const id = S.cfg.open; if (!id) return;
  const x = S.cfg.list.find(y => y.id === id), card = cfgCard(id), body = $("cfgBody");
  if (!next) cfgTurn++;
  if (cxSaveT) cxFlush(); if (voiceT) saveVoice(); if (S.cfg.flush) { S.cfg.flush(); S.cfg.flush = null; }
  S.cfg.open = null;
  if (!next) $("cfgCards").classList.remove("has");
  if (!card || !body || !x) return;
  const copy = body.cloneNode(true), vals = [...body.querySelectorAll("input,textarea,select")];
  copy.querySelectorAll("input,textarea,select").forEach((c, i) => { c.value = vals[i].value; c.checked = vals[i].checked; });
  const all = [...body.querySelectorAll("*")], twin = [...copy.querySelectorAll("*")];
  all.forEach((n, i) => { if (n.style.display === "none" || getComputedStyle(n).display === "none") twin[i].style.display = "none"; });
  [copy, ...twin].forEach(n => n.removeAttribute("id"));
  copy.style.height = body.offsetHeight + "px"; copy.inert = true;
  cfgPark(); body.replaceWith(copy);
  card.classList.remove("open", "still", "born"); card.querySelector(".cfghd").innerHTML = cfgHead(x, false); cfgRanks();
  copy.animate([{opacity: 1}, {opacity: 0}], {duration: 160 * SLOW, easing: "ease-out"});   // it's a new element: its opacity has nothing to fade from
  setTimeout(() => copy.remove(), 260 * SLOW);
  // a principle without a stance, or a voice without an author, isn't kept
  if ((S.cfg.section === "principles" && !(x.text || "").trim()) || x.id === "new") cfgGone(x.id);
}
/* A card leaves the list: it folds and fades, then the others close up. */
function cfgGone(id) {
  if (S.cfg.open === id) cfgClose();
  const card = cfgCard(id);
  S.cfg.list = S.cfg.list.filter(y => y.id !== id);
  if (!card) return;
  card.classList.add("gone"); card.dataset.id = ""; card.style.setProperty("--h", card.querySelector(".cfghd").offsetHeight + "px");
  setTimeout(() => { card.remove(); cfgRanks(); if (!S.cfg.list.length) cfgDraw(); }, 300 * SLOW);
}
/* A text box as tall as what's in it. */
function cfgGrow(t) { t.style.height = "auto"; t.style.height = t.scrollHeight + 2 + "px"; }
$("cfgCards").addEventListener("input", e => { if (e.target.matches("textarea")) cfgGrow(e.target); });
document.addEventListener("keydown", e => {   // Esc folds the card; again, leaves the page
  if (e.key === "Escape" && !e.defaultPrevented && S.cfg && S.cfg.open && !S.modals.length && !$("palOv").classList.contains("open")) { e.preventDefault(); e.stopPropagation(); cfgClose(); }
});
const cfgRow = (label, control) => `<div class="cfgrow"><label>${label}</label><div>${control}</div></div>`;
const CFGFOOT = `<div class="cfgfoot"><span class="muted cfgsaved" id="cfgSaved"></span><span class="sp"></span><button class="btn danger ib" id="cfgDel" title="Delete…" aria-label="Delete…">${icon("trash", 15)}</button></div>`;
/* The open card's body, by section: fields under one another, each named at its left. Answers with what to type in. */
async function cfgBody(x) {
  const s = S.cfg.section, body = $("cfgBody"), name = $("cfgName");
  if (s === "principles") {
    body.innerHTML = cfgRow("Stance", `<textarea class="f" id="cfgText" rows="2" dir="auto" placeholder="What every answer should do">${esc(x.text || "")}</textarea>`) + CFGFOOT;
    const text = $("cfgText"), changed = () => { x.name = name.value; x.text = text.value; cfgSavePrinciples(); };
    name.addEventListener("input", changed); text.addEventListener("input", changed);
    $("cfgDel").onclick = () => { if (!(x.text || "").trim() || confirm(`Delete the principle “${x.name || x.text}”?\n\nAnswers stop following it.`)) { cfgGone(x.id); cfgSavePrinciples(true); } };
    return x.name ? text : name;
  }
  if (s === "skills") {
    body.innerHTML = cfgRow("Instructions", `<textarea class="f cfgmono" id="cfgText" rows="6" spellcheck="false">${esc(x.body || "")}</textarea>`) + CFGFOOT;
    const text = $("cfgText"), said = $("cfgSaved");
    let t;
    const save = async () => {
      clearTimeout(t); S.cfg.flush = null;
      if (!name.value.trim()) { said.textContent = "A skill needs a name."; return; }
      try { Object.assign(x, await api(`/api/prompts/${x.id}`, {method: "PUT", body: JSON.stringify({name: name.value.trim(), body: text.value}), quiet: true})); said.textContent = "Saved"; tell("changed"); }
      catch (e) { said.isConnected ? said.textContent = "Not saved: " + e.message : errN(`“${x.name}” wasn't saved: ${e.message}`); }
    };
    const changed = () => { said.textContent = "Edited"; if (name.value.trim()) x.name = name.value.trim(); clearTimeout(t); S.cfg.flush = save; t = setTimeout(save, 700); };
    name.addEventListener("input", changed); text.addEventListener("input", changed);
    $("cfgDel").onclick = async () => {
      if (!confirm(`Delete the skill “${x.name}”?\n\nConversations that use it stop following it.`)) return;
      clearTimeout(t); S.cfg.flush = null;
      try { await api(`/api/prompts/${x.id}`, {method: "DELETE"}); tell("changed"); cfgGone(x.id); } catch (e) { errN(e.message); }
    };
    return x.fresh ? name : null;
  }
  if (s === "contexts") {
    S.cfg.inCard = true; S.cfg.parked = "ctx";
    body.appendChild($("cxBody"));
    body.insertAdjacentHTML("beforeend", CFGFOOT);
    $("cfgDel").onclick = () => tell("ctxdelete:" + x.id);
    await openCtxView(x.id);
    // the card's name is the scope's: what's typed there goes where the page keeps it (cxName), and saves
    name.addEventListener("input", () => { x.name = name.value; if ($("cxName")) $("cxName").value = name.value; cxChanged(); });
    return x.fresh ? name : null;
  }
  if (x.id === "new") {   // a voice starts from an author: made once it has one, then it has the rest
    body.innerHTML = cfgRow("Authors", `<div class="ac" id="nvAC"></div>`) + CFGFOOT;
    $("cfgDel").onclick = () => cfgGone("new");
    name.addEventListener("input", () => { x.name = name.value; });
    makeAC($("nvAC"), {placeholder: "Add an author", chipIcon: "user", chips: () => [], debounce: 200, fetch: creatorFetch, remove: () => {}, free: v => v,
      add: author => once("newVoice", null, async () => {
        $("cfgSaved").textContent = "Finding works…";
        try {
          const v = await api("/api/voices", {method: "POST", quiet: true, body: JSON.stringify({name: name.value.trim() || author.split(",")[0], authors: [author]})});
          const card = cfgCard("new"); x.id = v.id; x.name = v.name; tell("changed");
          if (!card || S.cfg.open !== "new") return;
          card.dataset.id = S.cfg.open = v.id; name.value = v.name;
          const box = body.parentNode, h = box.offsetHeight;
          body.innerHTML = ""; await cfgBody(x); body.querySelectorAll("textarea").forEach(cfgGrow);
          box.animate([{height: h + "px"}, {height: box.offsetHeight + "px"}], {duration: 280 * SLOW, easing: "cubic-bezier(.2,.8,.2,1)"});
        } catch (e) { const f = $("cfgSaved"); if (f) f.textContent = e.message; }
      })});
    return name;
  }
  S.cfg.inCard = true; S.cfg.parked = "voice";
  [...$("voiceView").children].forEach(n => { if (n.id !== "vTitle") body.appendChild(n); });
  await openVoice(x.id);
  name.addEventListener("input", () => { x.name = $("vName").value = name.value; $("vName").dispatchEvent(new Event("input")); });
  name.addEventListener("keydown", e => { if (e.key === "Enter" && !e.isComposing) { e.preventDefault(); saveVoice(); name.blur(); } });
  return null;
}
/* A voice's or a context's page goes back where it lives (its own view) when its card closes. */
function cfgPark() {
  if (!S.cfg || !S.cfg.parked) return;
  if (S.cfg.parked === "ctx") $("ctxView").appendChild($("cxBody"));
  else { const b = $("cfgBody"); if (b) [...b.children].forEach(n => $("voiceView").appendChild(n)); }
  S.cfg.parked = null; S.cfg.inCard = false; S.screen = "configure";
}
let cfgPT;
function cfgSavePrinciples(now) {
  const el = $("cfgSaved"); if (el) el.textContent = "Edited";
  clearTimeout(cfgPT);
  cfgPT = setTimeout(async () => {
    const body = S.cfg.list.filter(p => (p.text || "").trim()).map(p => ({id: p.id, name: p.name || "", text: p.text}));
    try {
      await api("/api/principles", {method: "PUT", body: JSON.stringify(body), quiet: true}); tell("changed");
      // a principle with no stance yet isn't kept: say so, rather than "Saved"
      const open = S.cfg.list.find(p => p.id === S.cfg.open), e2 = $("cfgSaved");
      if (e2) e2.textContent = open && !(open.text || "").trim() ? "Kept once it has a stance" : "Saved";
    }
    catch (e) { const e2 = $("cfgSaved"); if (e2) e2.textContent = "Not saved: " + e.message; }
  }, now ? 0 : 600);
}
/* Principles: dragged by their grip, the others moving aside. */
$("cfgCards").addEventListener("pointerdown", e => {
  const g = e.target.closest(".cfggrip"); if (!g || e.button) return;
  e.preventDefault();
  const el = g.closest(".cfgcard"), top = n => n.getBoundingClientRect().top;
  let y = e.clientY;
  el.classList.add("dragging");
  const move = v => {
    const dy = v.clientY - y; el.style.transform = `translateY(${dy}px)`;
    const next = dy > 0 ? el.nextElementSibling : el.previousElementSibling; if (!next || !next.classList.contains("cfgcard")) return;
    const r = next.getBoundingClientRect(), m = el.getBoundingClientRect(), mid = r.top + r.height / 2;
    if (!(dy > 0 ? m.bottom > mid : m.top < mid)) return;
    dy > 0 ? next.after(el) : next.before(el);
    next.animate([{transform: `translateY(${r.top - top(next)}px)`}, {transform: "none"}], {duration: 180 * SLOW, easing: "ease-out"});
    el.style.transform = ""; const base = top(el);
    y = v.clientY - (m.top - base); el.style.transform = `translateY(${m.top - base}px)`; cfgRanks();
  };
  const up = () => {
    removeEventListener("pointermove", move); removeEventListener("pointerup", up); removeEventListener("pointercancel", up);
    const at = el.style.transform; el.style.transform = ""; el.classList.remove("dragging");
    el.animate([{transform: at || "none"}, {transform: "none"}], {duration: 160 * SLOW, easing: "ease-out"});
    const order = [...document.querySelectorAll(".cfgcard")].map(c => c.dataset.id), was = S.cfg.list.map(p => p.id).join();
    S.cfg.list.sort((a, b) => order.indexOf(a.id) - order.indexOf(b.id));
    if (S.cfg.list.map(p => p.id).join() !== was) cfgSavePrinciples(true);
  };
  addEventListener("pointermove", move); addEventListener("pointerup", up); addEventListener("pointercancel", up);
});
/* Skills from .md files (Import…, or dropped on the page): each becomes a skill, named by its front matter's name, or
   else by the file's name; its whole text is the skill. */
async function cfgImport(files) {
  const md = [...files].filter(f => /\.(md|markdown)$/i.test(f.name) || f.type === "text/markdown");
  if (!md.length) { errN("Only .md files become skills."); return; }
  let last = null;
  for (const f of md) {
    const body = await f.text(), name = ((body.match(/^name:\s*(.+)$/m) || [])[1] || f.name.replace(/\.(md|markdown)$/i, "").replace(/^SKILL$/i, "skill")).trim();
    try { last = await api("/api/prompts", {method: "POST", body: JSON.stringify({name, body}), quiet: true}); S.cfg.list.push(last); }
    catch (e) { errN(`${f.name}: ${e.message}`); }
  }
  if (last) { tell("changed"); cfgDraw(); cfgOpen(last.id); }
}
document.addEventListener("dragover", e => { if (S.cfg && S.cfg.section === "skills" && $("cfgView").classList.contains("on") && [...e.dataTransfer.types].includes("Files")) { e.preventDefault(); document.body.classList.add("dropping"); } });
document.addEventListener("dragleave", e => { if (!e.relatedTarget) document.body.classList.remove("dropping"); });
document.addEventListener("drop", e => {
  document.body.classList.remove("dropping");
  if (!(S.cfg && S.cfg.section === "skills" && $("cfgView").classList.contains("on")) || !e.dataTransfer.files.length) return;
  e.preventDefault(); cfgImport(e.dataTransfer.files);
});

/* New, under the list or + in the sidebar: a card at the end of the list, open, its name ready to type. A skill and a
   scope are saved at once; a principle once it has a stance, a voice once it has an author. */
async function cfgNew() {
  const s = S.cfg.section, list = S.cfg.list;
  let x;
  try {
    if (s === "principles") x = {id: Math.random().toString(16).slice(2, 10), name: "", text: ""};
    else if (s === "skills") x = await api("/api/prompts", {method: "POST", body: JSON.stringify({name: "New skill", body: SKILL_NEW}), quiet: true});
    else if (s === "contexts") {
      const c = await api("/api/contexts", {method: "POST", body: JSON.stringify({title: "New scope", sources: NC_DEFAULT()}), quiet: true});
      x = {id: c.id, name: c.title}; tell("contexts");
    } else { if (list.some(v => v.id === "new")) return $("cfgName") && $("cfgName").focus(); x = {id: "new", name: ""}; }
  } catch (e) { errN(e.message); return; }
  if (s === "skills") tell("changed");
  x.fresh = true;
  if (!list.length) $("cfgCards").innerHTML = "";
  list.push(x);
  $("cfgCards").insertAdjacentHTML("beforeend", cfgCardHTML(x)); cfgRanks();
  cfgCard(x.id).classList.add("born");
  await cfgOpen(x.id); x.fresh = false;
}

/* =====================================================================
   Repeat: when the index updates itself, set like a repeating to-do in Things (the button right of Update)
   ===================================================================== */
const WEEKDAYS = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"];
const NTHS = [[1, "first"], [2, "second"], [3, "third"], [4, "fourth"], [-1, "last"]];
const ordinal = n => n + (n % 100 >= 11 && n % 100 <= 13 ? "th" : ({1: "st", 2: "nd", 3: "rd"}[n % 10] || "th"));
async function loadRepeat() {
  try { showRepeatView(await api("/api/index/repeat", {quiet: true})); } catch (e) { /* the card says nothing then */ }
}
function showRepeatView(v) {
  if (!v || v.error) return;
  S.repeat = v.rule; S.repeatText = v.text;
  if ($("repeatText")) $("repeatText").textContent = v.rule.kind === "never" ? "Repeat…" : v.text;
  $("btnRepeat").classList.toggle("on", v.rule.kind !== "never");
  $("btnRepeat").title = "Repeat: " + v.text;
  if (!$("repeatPop").hidden) renderRepeatNext(v.next, v.rule);
}
function toggleRepeat() {
  const pop = $("repeatPop");
  pop.hidden = !pop.hidden;
  if (!pop.hidden) { renderRepeat(S.repeat || {kind: "never"}); pop.querySelector("select").focus(); }
}
const opt = (v, label, cur) => `<option value="${v}" ${String(v) === String(cur) ? "selected" : ""}>${label}</option>`;
/* The editor for one rule: only the fields its kind needs. Every change saves (after a moment) and shows the next dates. */
function renderRepeat(r) {
  const k = r.kind || "never", every = r.every || 1, t = r.time || "03:00";
  const num = `<input class="f num" type="number" min="1" max="999" id="rpEvery" value="${every}">`;
  const time = `at <input class="f" type="time" id="rpTime" value="${t}">`;
  let line = "";
  if (k === "daily") line = `Every ${num} ${every == 1 ? "day" : "days"} ${time}`;
  if (k === "weekly") {
    const days = r.days && r.days.length ? r.days : [0];
    line = `Every ${num} ${every == 1 ? "week" : "weeks"} on ` + days.map((d, i) => `<select class="f rpDay">${WEEKDAYS.map((n, j) => opt(j, n, d)).join("")}</select>${days.length > 1 ? `<button class="btn ib" type="button" data-rmday="${i}" title="Remove this day">−</button>` : ""}`).join(" ")
      + (days.length < 7 ? ` <button class="btn ib" type="button" id="rpAddDay" title="Add a day">+</button>` : "") + ` ${time}`;
  }
  if (k === "monthly") {
    const on = r.on || {day: 1}, byWeekday = "weekday" in on;
    const first = byWeekday ? NTHS.map(([n, l]) => opt(n, l, on.nth)).join("")
      : [...Array(31)].map((_, i) => opt(i + 1, ordinal(i + 1), on.day)).join("") + opt(-1, "last", on.day);
    line = `Every ${num} ${every == 1 ? "month" : "months"} on the <select class="f" id="rpFirst">${first}</select>
      <select class="f" id="rpSecond">${opt("day", "day", byWeekday ? "" : "day")}${WEEKDAYS.map((n, j) => opt(j, n, byWeekday ? on.weekday : "")).join("")}</select> ${time}`;
  }
  if (k === "after") line = `${num} <select class="f" id="rpUnit">${["hours", "days", "weeks", "months"].map(u => opt(u, every == 1 ? u.slice(0, -1) : u, r.unit || "days")).join("")}</select> after the last update finished`;
  $("repeatPop").innerHTML = `<div class="rprow"><span style="display:inline-flex">${icon("repeat", 16)}</span><b>Repeat</b>
      <select class="f" id="rpKind">${[["never", "never"], ["daily", "daily"], ["weekly", "weekly"], ["monthly", "monthly"], ["after", "after completion"]].map(([v, l]) => opt(v, l, k)).join("")}</select></div>
    ${k === "never" ? `<div class="rpline">Only when you press Update.</div>` : `<div class="rpbox"><div class="rpline">${line}</div><div class="rpline" id="rpNext"></div></div>
      <label class="check" style="margin-top:8px"><input type="checkbox" id="rpLogin" ${r.login ? "checked" : ""}> Also when I log in</label>`}
    <div class="sdesc err" id="rpErr"></div>`;
  const pop = $("repeatPop");
  pop.oninput = pop.onchange = e => { e.stopPropagation(); repeatChanged(e.target); };
  pop.onclick = e => {
    const rm = e.target.closest("[data-rmday]");
    if (rm) { const d = readRepeat(); d.days.splice(+rm.dataset.rmday, 1); renderRepeat(d); saveRepeatSoon(d); }
    if (e.target.closest("#rpAddDay")) { const d = readRepeat(); d.days.push([0, 1, 2, 3, 4, 5, 6].find(x => !d.days.includes(x))); renderRepeat(d); saveRepeatSoon(d); }
  };
  pop.onkeydown = e => {
    if (e.key === "Escape") { e.stopPropagation(); pop.hidden = true; $("btnRepeat").focus(); }
    // ↵ in a field: keep what's there and close (the change is saved at once instead of after a pause)
    if (e.key === "Enter" && !e.isComposing && e.target.matches("input, select")) {
      e.preventDefault(); e.stopPropagation(); clearTimeout(repeatT);
      api("/api/index/repeat", {method: "POST", body: JSON.stringify({rule: readRepeat()}), quiet: true}).then(showRepeatView).catch(x => $("rpErr") && ($("rpErr").textContent = x.message));
      pop.hidden = true; $("btnRepeat").focus();
    }
  };
  previewRepeat(r);
}
/* the rule as the editor shows it now */
function readRepeat() {
  const k = $("rpKind").value, r = {kind: k};
  if (k === "never") return r;
  r.every = +($("rpEvery") && $("rpEvery").value) || 1;
  r.login = !!($("rpLogin") && $("rpLogin").checked);
  if ($("rpTime")) r.time = $("rpTime").value || "03:00";
  // (Right after the kind changes, the fields are still the old kind's: what's missing takes its default.)
  if (k === "weekly") { r.days = [...document.querySelectorAll("#repeatPop .rpDay")].map(x => +x.value); if (!r.days.length) r.days = [0]; }
  if (k === "monthly") {
    if ($("rpFirst") && $("rpSecond")) {
      const a = $("rpFirst").value, b = $("rpSecond").value;
      r.on = b === "day" ? {day: +a} : {nth: [1, 2, 3, 4, -1].includes(+a) ? +a : 1, weekday: +b};
    } else r.on = {day: 1};
  }
  if (k === "after") r.unit = $("rpUnit") ? $("rpUnit").value : "days";
  if (S.repeat && S.repeat.anchor) r.anchor = S.repeat.anchor;
  return r;
}
function repeatChanged(target) {
  let r = readRepeat();
  // A new kind, or "day" ↔ a weekday in monthly, changes which fields there are: draw the editor again.
  if (target.id === "rpKind") r = Object.assign({every: 1, time: "03:00", days: [0], login: !!(S.repeat && S.repeat.login)}, r, target.value === "after" ? {unit: "days", every: 1} : {});
  if (target.id === "rpKind" || target.id === "rpSecond" || target.id === "rpEvery") {
    const focus = target.id; renderRepeat(r); const el = $(focus); if (el) { el.focus(); if (focus === "rpEvery") el.select(); }
  }
  saveRepeatSoon(r);
}
let repeatT;
function saveRepeatSoon(r) {
  clearTimeout(repeatT);
  repeatT = setTimeout(async () => {
    try { const v = await api("/api/index/repeat", {method: "POST", body: JSON.stringify({rule: r}), quiet: true}); $("rpErr") && ($("rpErr").textContent = ""); showRepeatView(v); }
    catch (e) { if ($("rpErr")) $("rpErr").textContent = e.message; }
  }, 600);
}
async function previewRepeat(r) {
  if (r.kind === "never") return;
  try { const v = await api("/api/index/repeat/preview", {method: "POST", body: JSON.stringify({rule: r}), quiet: true}); if (!v.error) renderRepeatNext(v.next, r); } catch (e) {}
}
function renderRepeatNext(next, r) {
  const el = $("rpNext"); if (!el) return;
  const fmt = ts => new Date(ts * 1000).toLocaleString([], {month: "short", day: "numeric", ...(r.kind === "after" ? {hour: "numeric", minute: "2-digit"} : {})});
  el.innerHTML = next && next.length ? `Next: <span class="muted">${next.map(fmt).join(", ")}${r.kind === "after" ? "" : ", …"}</span>` : "";
}

attachChecks(document);

// Scroll bars only while scrolling (see app.css): whatever is scrolling gets .scrolling, gone a moment after it stops.
document.addEventListener("scroll", e => {
  const el = e.target === document ? document.documentElement : e.target;
  if (!el.classList) return;
  el.classList.add("scrolling");
  clearTimeout(el._scrollEnd);
  el._scrollEnd = setTimeout(() => el.classList.remove("scrolling"), 900);
}, true);
