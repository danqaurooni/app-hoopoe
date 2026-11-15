/* Ibid. — interface. Plain JavaScript, no build step. */
"use strict";

/* =====================================================================
   basics
   ===================================================================== */
const $ = id => document.getElementById(id);
const esc = s => String(s ?? "").replace(/[&<>"']/g, c => ({"&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;"}[c]));
let TOKEN = new URLSearchParams(location.search).get("t");
try { if (TOKEN) sessionStorage.setItem("ibid-token", TOKEN); else TOKEN = sessionStorage.getItem("ibid-token"); } catch (e) {}
const S = {wss: [], conv: null, convs: [], ctx: [{type: "library"}], prompts: [], items: {}, busy: false, runs: {}, accent: "#2f6fed", memory: [], memFilter: "all",
  insp: "conv", screen: "chat", tags: null, voices: [], prefs: {}, modals: [], pickFor: null, picked: [], archiveOpen: false, archiveShown: false};
const ACCENTS = [["Blue", "#2f6fed"], ["Purple", "#8e4ec6"], ["Pink", "#e0457b"], ["Red", "#e5484d"], ["Orange", "#f2771a"],
  ["Yellow", "#e6b800"], ["Green", "#30a46c"], ["Teal", "#12a5a5"], ["Graphite", "#6e6e73"]];
const PROV = {source_evidence: "Source", assistant_synthesis: "Synthesis", user_interpretation: "Your interpretation", open_question: "Open question"};
const NEEDS_APPROVAL = ["user_interpretation", "open_question"];
const STANDARD = {depth: "standard", language: "standard", length: "paragraph", voice: ""};

/* ---------- icons: minimal, monochrome, original line drawings ---------- */
const P = {
  search: '<circle cx="11" cy="11" r="6.5"/><path d="M16 16l4.5 4.5"/>',
  chev: '<path d="M6 9l6 6 6-6"/>',
  grip: '<circle cx="9" cy="6" r=".9"/><circle cx="15" cy="6" r=".9"/><circle cx="9" cy="12" r=".9"/><circle cx="15" cy="12" r=".9"/><circle cx="9" cy="18" r=".9"/><circle cx="15" cy="18" r=".9"/>',
  plus: '<path d="M12 5v14M5 12h14"/>', minus: '<path d="M5 12h14"/>',
  gear: '<path d="M12.22 2h-.44a2 2 0 0 0-2 2v.18a2 2 0 0 1-1 1.73l-.43.25a2 2 0 0 1-2 0l-.15-.08a2 2 0 0 0-2.73.73l-.22.38a2 2 0 0 0 .73 2.73l.15.1a2 2 0 0 1 1 1.72v.51a2 2 0 0 1-1 1.74l-.15.09a2 2 0 0 0-.73 2.73l.22.38a2 2 0 0 0 2.73.73l.15-.08a2 2 0 0 1 2 0l.43.25a2 2 0 0 1 1 1.73V20a2 2 0 0 0 2 2h.44a2 2 0 0 0 2-2v-.18a2 2 0 0 1 1-1.73l.43-.25a2 2 0 0 1 2 0l.15.08a2 2 0 0 0 2.73-.73l.22-.39a2 2 0 0 0-.73-2.73l-.15-.08a2 2 0 0 1-1-1.74v-.5a2 2 0 0 1 1-1.74l.15-.09a2 2 0 0 0 .73-2.73l-.22-.38a2 2 0 0 0-2.73-.73l-.15.08a2 2 0 0 1-2 0l-.43-.25a2 2 0 0 1-1-1.73V4a2 2 0 0 0-2-2z"/><circle cx="12" cy="12" r="3"/>',
  flag: '<path d="M5 21V4h12l-2 4 2 4H5"/>',
  library: '<path d="M3 9l9-5 9 5M5 10v8M9.5 10v8M14.5 10v8M19 10v8M3 20.5h18"/>',
  books: '<path d="M5 4h3v16H5zM10 4h3v16h-3zM15.2 5.2l2.9-.8 3.6 14.6-2.9.8z"/>',
  globe: '<circle cx="12" cy="12" r="9"/><path d="M3 12h18M12 3c2.6 2.6 3.8 5.6 3.8 9s-1.2 6.4-3.8 9c-2.6-2.6-3.8-5.6-3.8-9S9.4 5.6 12 3z"/>',
  note: '<path d="M6 3h9l4 4v14H6zM15 3v4h4M9 12h7M9 16h5"/>',
  folder: '<path d="M3 6.5C3 5.7 3.7 5 4.5 5H9l2 2.2h8.5c.8 0 1.5.7 1.5 1.5v8.8c0 .8-.7 1.5-1.5 1.5h-15c-.8 0-1.5-.7-1.5-1.5z"/>',
  chat: '<path d="M4 5h16v11H9.5L5 19.5V16H4z"/>',
  pin: '<path d="M9 3h6l-1 6 3.5 3.5h-11L10 9zM12 12.5V21"/>',
  voice: '<circle cx="9" cy="8" r="3.5"/><path d="M2.5 20a6.5 6.5 0 0 1 13 0M17 6.5a4 4 0 0 1 0 5M19.5 4a7.5 7.5 0 0 1 0 10"/>',
  target: '<circle cx="12" cy="12" r="8.5"/><circle cx="12" cy="12" r="4.5"/><circle cx="12" cy="12" r=".8"/>',
  sliders: '<path d="M4 7h9M17 7h3M4 17h3M11 17h9"/><circle cx="15" cy="7" r="2"/><circle cx="9" cy="17" r="2"/>',
  bookmark: '<path d="M6.5 3.5h11v17l-5.5-4-5.5 4z"/>',
  refresh: '<path d="M20 12a8 8 0 1 1-2.4-5.7M20 4v5h-5"/>',
  sideleft: '<rect x="3" y="4.5" width="18" height="15" rx="2"/><path d="M9 4.5v15"/>',
  sideright: '<rect x="3" y="4.5" width="18" height="15" rx="2"/><path d="M15 4.5v15"/>',
  up: '<path d="M12 19V5M5.5 11.5L12 5l6.5 6.5"/>',
  palette: '<path d="M12 3a9 9 0 1 0 0 18c1.1 0 1.6-.8 1.6-1.6 0-1-.8-1.3-.8-2.2 0-.9.7-1.5 1.6-1.5H17a4 4 0 0 0 4-4C21 6.9 17 3 12 3z"/><circle cx="7.5" cy="11" r=".8"/><circle cx="10.5" cy="7" r=".8"/><circle cx="15" cy="7.5" r=".8"/>',
  keyboard: '<rect x="2.5" y="6" width="19" height="12" rx="2"/><path d="M6 10h.01M9.5 10h.01M13 10h.01M16.5 10h.01M7 14h10"/>',
  database: '<ellipse cx="12" cy="5.5" rx="7.5" ry="2.8"/><path d="M4.5 5.5v13c0 1.5 3.4 2.8 7.5 2.8s7.5-1.3 7.5-2.8v-13M4.5 12c0 1.5 3.4 2.8 7.5 2.8s7.5-1.3 7.5-2.8"/>',
  pulse: '<path d="M3 12h4l2.5-6 5 12 2.5-6h4"/>',
  x: '<path d="M6.5 6.5l11 11M17.5 6.5l-11 11"/>', check: '<path d="M5 12.5l4.5 4.5L19 7.5"/>',
  export: '<path d="M12 15V4M7.5 8.5L12 4l4.5 4.5M5 14v4.5c0 .8.7 1.5 1.5 1.5h11c.8 0 1.5-.7 1.5-1.5V14"/>',
  import: '<path d="M12 4v11M7.5 10.5L12 15l4.5-4.5M5 14v4.5c0 .8.7 1.5 1.5 1.5h11c.8 0 1.5-.7 1.5-1.5V14"/>',
  trash: '<path d="M4.5 7h15M10 11v6M14 11v6M6.5 7l1 13h9l1-13M9.5 7V4h5v3"/>',
  sparkle: '<path d="M12 3.5l1.7 5.1 5.1 1.7-5.1 1.7L12 17.1l-1.7-5.1-5.1-1.7 5.1-1.7zM18.5 16l.7 2 2 .7-2 .7-.7 2-.7-2-2-.7 2-.7z"/>',
  swap: '<path d="M7 4L3.5 7.5 7 11M3.5 7.5H17M17 13l3.5 3.5L17 20M20.5 16.5H7"/>',
  layers: '<path d="M12 3.5l8.5 4.5-8.5 4.5L3.5 8zM3.5 12.5l8.5 4.5 8.5-4.5"/>',
  lines: '<path d="M4.5 7h15M4.5 12h15M4.5 17h9"/>', text: '<path d="M5.5 6h13M12 6v13"/>',
  edit: '<path d="M4.5 19.5h4l10.5-10.5-4-4L4.5 15.5z"/>',
  archive: '<rect x="3.5" y="4.5" width="17" height="4" rx="1"/><path d="M5.5 8.5v11h13v-11M10 12.5h4"/>',
  external: '<path d="M14 4h6v6M20 4l-8.5 8.5M18 14v5c0 .6-.4 1-1 1H5c-.6 0-1-.4-1-1V7c0-.6.4-1 1-1h5"/>',
  reveal: '<path d="M3.5 12h11M11 8l4 4-4 4M19.5 4.5v15"/>',
  pdf: '<path d="M6 3h9l4 4v14H6zM15 3v4h4"/><path d="M9 14.5h6M9 17.5h4"/>',
  tag: '<path d="M3.5 3.5h7.5l9.5 9.5-7.5 7.5-9.5-9.5z"/><circle cx="8" cy="8" r="1.4"/>',
  user: '<circle cx="12" cy="8" r="4"/><path d="M4.5 20.5a7.5 7.5 0 0 1 15 0"/>',
  command: '<path d="M9 9V6.5A2.5 2.5 0 1 0 6.5 9H17.5A2.5 2.5 0 1 0 15 6.5v11a2.5 2.5 0 1 0 2.5-2.5h-11A2.5 2.5 0 1 0 9 17.5z"/>',
  history: '<circle cx="12" cy="12" r="8.5"/><path d="M12 7.5V12l3 2"/>',
  eye: '<path d="M2.5 12S6 5.5 12 5.5 21.5 12 21.5 12 18 18.5 12 18.5 2.5 12 2.5 12z"/><circle cx="12" cy="12" r="2.8"/>',
  copy: '<rect x="8.5" y="8.5" width="11" height="11" rx="2"/><path d="M15.5 8.5V6c0-.8-.7-1.5-1.5-1.5H6c-.8 0-1.5.7-1.5 1.5v8c0 .8.7 1.5 1.5 1.5h2.5"/>',
  quote: '<path d="M9.5 7H6v5h3.5v.5c0 1.8-1 3-2.5 3.5M18 7h-3.5v5H18v.5c0 1.8-1 3-2.5 3.5"/>',
  more: '<circle cx="6" cy="12" r="1.3"/><circle cx="12" cy="12" r="1.3"/><circle cx="18" cy="12" r="1.3"/>',
  filter: '<path d="M4 6h16M7 12h10M10 18h4"/>',
  mic: '<rect x="9" y="3" width="6" height="11" rx="3"/><path d="M5.5 11a6.5 6.5 0 0 0 13 0M12 17.5V21M9 21h6"/>',
  doc: '<path d="M7 3h7l4 4v14H7z"/><path d="M14 3v4h4M10 12h5M10 16h5"/>',
  flash: '<path d="M13 3L5 13.5h6L10 21l8-10.5h-6z"/>',
  monitor: '<rect x="3" y="4.5" width="18" height="12" rx="2"/><path d="M9 20h6M12 16.5V20"/>',
  sun: '<circle cx="12" cy="12" r="3.8"/><path d="M12 3v1.8M12 19.2V21M3 12h1.8M19.2 12H21M5.6 5.6l1.3 1.3M17.1 17.1l1.3 1.3M5.6 18.4l1.3-1.3M17.1 6.9l1.3-1.3"/>',
  moon: '<path d="M19.5 14.5A8 8 0 0 1 9.5 4.5a8 8 0 1 0 10 10z"/>',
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
   notices — minimal by default; errors stay until clicked; everything goes to Activity
   ===================================================================== */
function activity(text, level = "info", kind = "notice") {
  clog("activity", {text, level}, level);
  try { fetch("/api/activity", {method: "POST", headers: {"Content-Type": "application/json", "X-RC-Token": TOKEN || ""}, body: JSON.stringify({text, level, kind})}).catch(() => {}); } catch (e) {}
}
/* notice(text, {level: info|ok|warn|error, important, ms, busy, force}) */
function notice(text, o = {}) {
  const level = o.level || "info";
  if (!o.busy) activity(text, level === "ok" ? "info" : level);
  const verbose = S.prefs.notices_mode === "verbose";
  if (!o.force && !o.busy && !verbose && !o.important && level !== "error" && level !== "warn") return null;
  // The same warning or note isn't shown again for ten minutes (pages reload as you move through Settings in the Mac app).
  if (!o.force && !o.busy && (level === "warn" || level === "info")) {
    try {
      const seen = JSON.parse(localStorage.getItem("ibid.noticesSeen") || "{}"), now = Date.now();
      if (seen[text] && now - seen[text] < 600000) return null;
      seen[text] = now;
      for (const k in seen) if (now - seen[k] > 600000) delete seen[k];
      localStorage.setItem("ibid.noticesSeen", JSON.stringify(seen));
    } catch (e) {}
  }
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
const warnN = t => notice(t, {level: "warn"});
const errN = t => notice(t, {level: "error"});

/* ---------- waiting: blur in; if it drags on, pulse (never fully clear); blur out when done ---------- */
const LAG_LABELS = [
  [/^PUT \/api\/workspaces\/[^/]+\/sources/, "Updating the workspace's sources…"],
  [/^POST \/api\/workspaces$/, "Creating the workspace…"],
  [/^POST \/api\/workspaces\/[^/]+\/refresh/, "Re-reading the workspace's tags from Zotero…"],
  [/^POST \/api\/voices\/[^/]+\/draft/, "Drafting the voice's profile from the texts (a few minutes)…"],
  [/^POST \/api\/voices$/, "Building the voice…"],
  [/^PATCH \/api\/voices/, "Updating the voice…"],
  [/^POST \/api\/snapshot\/inspect/, "Reading the snapshot file…"],
  [/^POST \/api\/feedback/, "Saving…"],
  [/^GET \/api\/conversations\/[^/]+\/messages/, "Opening the conversation…"],
  [/^GET \/api\/workspaces\/[^/]+\/items/, "Loading the workspace's sources…"],
  [/^GET \/api\/index\/settings/, "Reading the index settings…"],
  [/^GET \/api\/tags$/, "Reading your Zotero tags…"],
];
const NO_LAG = /^(GET \/api\/(status|maintenance|library\/search|creators|workspaces\/[^/]+\/search|appearance|ui|activity|index\/status)|POST \/api\/(tags\/preview|voices\/preview|pick|activity))/;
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
  try { r = await fetch(path, {...opts, headers: {"Content-Type": "application/json", "X-RC-Token": TOKEN || "", ...(opts.headers || {})}}); }
  catch (e) { clearTimeout(lagT); if (lagN) lagEnd(lagN, t0); clog("api.fail", {path, msg: e.message}, "error"); throw new Error("Ibid.'s server isn't responding. Is the Terminal window with `ibid serve` still open?"); }
  clearTimeout(lagT); if (lagN) lagEnd(lagN, t0);
  const ms = Math.round(performance.now() - t0);
  if (!/status|maintenance|activity/.test(path)) clog("api", {path: path.split("?")[0], status: r.status, ms}, ms > 3000 ? "warn" : "info");
  if (!r.ok) {
    let d = await r.text(); try { d = JSON.parse(d).detail; } catch (e) {}
    if (r.status >= 500 && /^Internal Server Error/.test(String(d))) d = "Something went wrong inside Ibid. Details are in Settings → Activity (technical events).";
    clog("api.error", {path, status: r.status, msg: String(d).slice(0, 200)}, "error");
    const err = new Error(d); err.status = r.status; throw err;
  }
  // Inside the native Mac app: tell it something changed so its lists refresh.
  if ((opts.method || "GET") !== "GET" && !/activity|feedback$/.test(path)) { try { window.webkit.messageHandlers.ibid.postMessage(sig); } catch (e) {} }
  return r.json();
}

/* =====================================================================
   commands and hotkeys
   ===================================================================== */
const MAC = /Mac|iPhone|iPad/.test(navigator.platform);
const CMDS = [];
function cmd(id, name, ico, key, fn, opts = {}) { CMDS.push({id, name, icon: ico, key, run: fn, ...opts}); }
function hk(id) { const c = CMDS.find(c => c.id === id); if (!c) return ""; const o = (S.prefs.hotkeys || {})[id]; return o === undefined ? (c.key || "") : o; }
function run(id, ...a) { const c = CMDS.find(c => c.id === id); if (!c) return; clog("cmd", {id}); if (c.when && !c.when()) { if (c.whenMsg) notice(c.whenMsg, {level: "warn"}); return; } return c.run(...a); }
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
  cmd("conv.search", "Search conversations", "search", "⌘O", () => openPalette(convProvider()));
  cmd("palette.open", "Command palette", "command", "⌘P", () => openPalette(commandProvider()));
  cmd("sources.open", "Sources: search, add, remove, open", "books", "⌘R", () => openPalette(sourcesProvider("", S.screen === "ctxview" ? S.cxView : null)));
  cmd("context.add", "Add to the environment…", "layers", "⌘E", () => openPalette(ctxProvider()));
  cmd("collections.open", "Collections: add or remove", "tag", "", () => openPalette(collectionsProvider()));
  cmd("context.file", "Attach a file…", "doc", "", () => $("fileIn").click());
  cmd("context.new", "New context…", "folder", "", () => openWsSheet());
  cmd("prompt.new", "New persistent instruction…", "sparkle", "", () => openPromptSheet());
  cmd("skill.import", "Import skill…", "import", "", () => $("skillIn").click());
  cmd("conv.new", "New conversation", "chat", "⌥⌘N", () => newConv());
  cmd("conv.delete", "Move this conversation to the trash", "trash", "", () => trashConv(S.conv), {when: () => !!S.conv, whenMsg: "Open a conversation first."});
  cmd("trash.show", "Show the trash", "trash", "", () => showTrash(true));
  cmd("trash.empty", "Empty the trash", "trash", "", () => emptyTrash());
  cmd("voice.new", "New voice", "voice", "", () => openVoiceSheet());
  cmd("voice.list", "Voices: use, edit or delete", "voice", "", () => leftTab("voices"));
  cmd("conv.switch", "Switch to a recent conversation", "history", "⌃Tab", () => switcherNext());
  cmd("conv.pin", "Pin or unpin this conversation", "pin", "", () => pinConv(S.conv, !(cur() && cur().pinned)), {when: () => !!S.conv, whenMsg: "Open a conversation first."});
  cmd("conv.rename", "Rename this conversation", "edit", "", () => renameConv(S.conv), {when: () => !!S.conv, whenMsg: "Open a conversation first."});
  cmd("conv.archive", "Archive or unarchive this conversation", "archive", "", () => archiveConv(S.conv, !(cur() && cur().archived)), {when: () => !!S.conv, whenMsg: "Open a conversation first."});
  cmd("archive.show", "Show archived conversations", "archive", "", () => { leftTab("conv"); showArchive(true); });
  cmd("view.sort", "Conversations: newest or oldest first", "lines", "", () => setView({sort: VIEW().sort === "old" ? "new" : "old"}));
  cmd("view.group", "Conversations: group by nothing, context or voice", "folder", "", () => setView({group: {"": "context", context: "voice", voice: ""}[VIEW().group || ""]}));
  cmd("focus.ask", "Focus the question box", "text", "/", () => { showChat(); $("q").focus(); });
  cmd("dictate", "Dictate a question", "mic", "", () => dictate());
  cmd("conv.settings", "Conversation settings: depth, length, language, voice", "sliders", "", () => csetMenu({currentTarget: $("cset"), type: "click", preventDefault() {}, stopPropagation() {}}));
  cmd("tab.environment", "Show the environment", "layers", "⌥⌘1", () => inspTab("env"));
  cmd("tab.sources", "Show sources", "books", "⌥⌘2", () => inspTab("sources"));
  cmd("tab.citations", "Show citations", "quote", "", () => { inspTab("sources"); setTimeout(() => { const g = document.querySelector('[data-grp="cited"]'); if (g) g.scrollIntoView({block: "start"}); }, 50); });
  cmd("tab.collections", "Show collections", "tag", "", () => { inspTab("sources"); setTimeout(() => { const g = document.querySelector('[data-grp="collections"]'); if (g) g.scrollIntoView({block: "start"}); }, 50); });
  cmd("left.conversations", "Show conversations", "chat", "", () => leftTab("conv"));
  cmd("left.voices", "Show voices", "voice", "", () => leftTab("voices"));
  cmd("left.contexts", "Show contexts", "folder", "", () => leftTab("contexts"));
  cmd("pane.left", "Show or hide the left pane", "sideleft", "⌃⌘L", () => togglePane("left"));
  cmd("pane.right", "Show or hide the right pane", "sideright", "⌃⌘R", () => togglePane("right"));
  for (const [k, name, ic] of [["depth", "Depth", "layers"], ["length", "Length", "lines"], ["language", "Language", "text"]]) {
    cmd(`${k}.up`, `${name}: one step up`, ic, "", () => stepControl(k, +1));
    cmd(`${k}.down`, `${name}: one step down`, ic, "", () => stepControl(k, -1));
  }
  cmd("settings.open", "Open settings", "gear", "⌘,", () => leftTab("settings"));
  cmd("hotkeys.open", "Hotkeys", "keyboard", "", () => { leftTab("settings"); showSettings("hotkeys"); renderLeft(); });
  cmd("activity.open", "Activity log", "pulse", "", () => { leftTab("settings"); showSettings("activity"); renderLeft(); });
  cmd("feedback.new", "Report a problem", "flag", "", () => openFeedback());
  cmd("feedback.open", "Feedback reports", "flag", "", () => leftTab("feedback"));
  cmd("usage.refresh", "Refresh Claude usage", "pulse", "", () => loadUsage(true));
  cmd("snapshot.update", "Update snapshot (OCR, index, notes)", "refresh", "", () => startUpdate());
  cmd("snapshot.take", "Take snapshot", "export", "", () => takeSnapshot());
  cmd("snapshot.export", "Take snapshot to another folder…", "export", "", () => exportSnap());
  cmd("snapshot.import", "Import snapshot…", "import", "", () => importSnap());
  cmd("chat.show", "Back to the conversation", "chat", "", () => { leftTab("conv"); showChat(); });
}
document.addEventListener("keydown", e => {
  if (e.isComposing || e.keyCode === 229) return;
  if (S.recording) return;  // hotkey editor is listening
  const c = comboOf(e); if (!c) return;
  const inField = /^(INPUT|TEXTAREA|SELECT)$/.test(e.target.tagName) || e.target.isContentEditable;
  if (S.modals.length) {  // inside a modal only the palette keys and the modal's own keys work
    if (SW && hk("conv.switch") === c) { e.preventDefault(); switcherNext(); return; }
    const id = CMDS.find(x => hk(x.id) === c && ["palette.open", "sources.open", "conv.search", "context.add"].includes(x.id));
    if (id) { e.preventDefault(); closeModal(true); run(id.id); }
    return;
  }
  if (e.key === "Escape") { hidePeek(); closeMenu(); if (S.screen !== "chat") showChat(); return; }
  const target = CMDS.find(x => hk(x.id) === c);
  if (!target) return;
  if (inField && !/[⌘⌃⌥]/.test(c)) return;  // plain keys type into fields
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
  clearTimeout(tipT); $("tip").style.display = "none"; hidePeek();
  setTimeout(() => { const f = ov.querySelector("[autofocus]") || ov.querySelector("input,textarea"); if (f) f.focus(); }, 20);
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
/* Inside the Mac app a page never falls back to the web app's own chat: when the last sheet closes over nothing
   (a new voice or context dismissed with Esc), the Mac app goes back to where you were. */
function embedLeftEmpty() {
  if (!S.embedReady || S.modals.length || S.screen !== "chat") return;
  try { window.webkit.messageHandlers.ibid.postMessage("close"); } catch (x) {}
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
  $("palIn").value = prov.initial || ""; $("palIn").placeholder = prov.placeholder;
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
$("palList").addEventListener("mousemove", e => { const d = e.target.closest(".it"); if (d && +d.dataset.n !== PAL.idx) { PAL.idx = +d.dataset.n; palRender(); } });
$("palList").addEventListener("click", e => {
  const d = e.target.closest(".it"); if (!d) return;
  PAL.idx = +d.dataset.n; const it = palCur();
  if ((e.metaKey || e.ctrlKey || e.target.closest(".pk")) && PAL.prov.many && it && it.sel) { palToggle(it); palRender(); $("palIn").focus(); return; }
  const acts = palActs(); palDo(acts && acts[0]);
});
$("palPrimary").onclick = () => { const acts = palActs(); palDo(acts && acts[0]); };
$("palActBtn").onclick = () => palActions();

function match(q, ...fields) {
  const words = q.toLowerCase().split(/\s+/).filter(Boolean);
  const hay = fields.join(" ").toLowerCase();
  if (!words.every(w => hay.includes(w))) return -1;
  return fields[0].toLowerCase().startsWith(words[0] || "") ? 2 : 1;
}

/* ---------- palettes: conversations (⌘O), commands (⌘P), context (⌘E), sources (⌘R) ---------- */
function rankList(q, list, f) { return list.map(x => [match(q, ...f(x)), x]).filter(([s]) => s >= 0).sort((a, b) => b[0] - a[0]).map(([, x]) => x); }
function convItem(c) {
  const v = c.controls && c.controls.voice ? voiceName(c.controls.voice) : "";
  return {icon: c.archived ? "archive" : c.pinned ? "pin" : "chat", title: c.title,
    sub: c.snippet || [ctxSummary(c.context), v && "voice: " + v].filter(Boolean).join(" · "), acc: c.last || c.created ? esc(fmtTime(c.last || c.created)) : "",
    actions: [{label: "Open conversation", icon: "chat", run: () => openConv(c.id)},
      {label: c.pinned ? "Unpin" : "Pin", icon: "pin", key: "⌘↵", run: async () => { await pinConv(c.id, !c.pinned); return "keep"; }},
      {label: "Rename…", icon: "edit", key: "⇧↵", run: () => renameConv(c.id)},
      {label: c.archived ? "Unarchive" : "Archive", icon: "archive", key: "⌥↵", run: async () => { await archiveConv(c.id, !c.archived); return "keep"; }}]
      .concat(c.id !== S.conv ? [{label: "Add to this conversation", icon: "layers", key: "⌃↵", run: () => addCtx({type: "conversation", id: c.id})}] : [])
      .concat([{label: "Delete", icon: "trash", run: async () => { await trashConv(c.id); return "keep"; }}])};
}
function convProvider() {
  return {
    placeholder: "Search conversations: titles and everything said", icon: "chat", debounce: 150,
    async search(q) {
      q = q.trim(); const out = [];
      const sec = (t, l) => { if (l.length) out.push({sec: t}, ...l); };
      if (!q) {
        const live = S.convs.filter(c => !c.archived && !c.deleted);
        sec("Pinned", live.filter(c => c.pinned).map(convItem));
        sec("Recent", live.filter(c => !c.pinned).slice(0, 15).map(convItem));
        return out;
      }
      let found = rankList(q, S.convs.filter(c => !c.deleted), c => [c.title]);
      if (q.length >= 2) {
        try {
          const res = await api(`/api/conversations/search?q=${encodeURIComponent(q)}`, {quiet: true});
          const seen = new Set(found.map(c => c.id));
          found = found.map(c => ({...c, snippet: (res.find(r => r.id === c.id) || {}).snippet || ""}))
            .concat(res.filter(r => !seen.has(r.id) && !r.deleted).map(r => ({...(S.convs.find(c => c.id === r.id) || {}), ...r})));
        } catch (e) {}
      }
      sec("Conversations", found.filter(c => !c.archived).slice(0, 30).map(convItem));
      sec("Archived", found.filter(c => c.archived).slice(0, 15).map(convItem));
      return out;
    },
    empty: q => q ? `No conversation mentions “${q}”.` : "No conversations yet.",
  };
}
function commandProvider() {
  return {
    placeholder: "Run a command", icon: "command", debounce: 60,
    async search(q) {
      const out = [], sec = (t, l) => { if (l.length) out.push({sec: t}, ...l); };
      const cmdItems = CMDS.filter(c => !c.hidden).map(c => ({icon: c.icon, title: c.name, key: hk(c.id), actions: [{label: "Run", icon: "flash", run: () => run(c.id)}]}));
      const voiceItems = [{id: "", name: "Neutral", slug: "neutral"}, ...S.voices].map(v => ({icon: "voice", title: `Voice: ${v.name}`, sub: v.id ? `/voice ${v.slug} · ${v.n_works} works` : "Ibid.'s own voice",
        actions: [{label: "Use in this conversation", icon: "voice", run: () => setVoice(v.id)}].concat(v.id ? [{label: "Edit voice", icon: "edit", key: "⌘↵", run: () => openVoice(v.id)},
          {label: "Delete voice…", icon: "trash", key: "⌥↵", run: () => deleteVoiceById(v.id)}] : [])}));
      if (!q.trim()) { sec("Commands", cmdItems); return out; }
      sec("Commands", rankList(q, cmdItems, c => [c.title]));
      sec("Voices", rankList(q, voiceItems, v => [v.title, v.sub]));
      return out;
    },
    empty: q => `No command matches “${q}”.`,
  };
}
const CHECK = () => `<span class="inws">${icon("check", 15)}</span>`;
function ctxProvider(only = "") {
  const has = a => S.ctx.some(x => sameAtt(x, a));
  const item = (a, extra = {}) => {
    const L = ctxLabel(a), on = has(a);
    return {icon: L.icon, title: L.title, sub: extra.sub ?? L.sub, acc: on ? CHECK() : "", sel: extra.sel,
      actions: [{label: on ? "Remove from this conversation" : "Add to this conversation", icon: on ? "minus" : "plus", run: async () => { on ? await removeCtx(a) : await addCtx(a); return "keep"; }}, ...(extra.actions || [])]};
  };
  const later = fn => () => { setTimeout(fn, 0); };  // after the palette closes
  const titles = {scope: "Scope", contexts: "Other contexts", instructions: "Persistent instructions", attachments: "Attachments", others: "Other conversations"};
  return {
    placeholder: only ? `Add ${titles[only].toLowerCase()}` : "Add to the environment: scope, collections, contexts, instructions, attachments, conversations",
    icon: "layers", debounce: 200, scope: S.conv ? "→ this conversation" : "→ the new conversation",
    async search(q) {
      q = q.trim(); const out = [], sec = (k, l) => { if (l.length && (!only || only === k)) out.push({sec: titles[k]}, ...l); };
      const R = (list, f) => q ? rankList(q, list, f) : list;
      const fits = (...w) => !q || w.some(x => x.includes(q.toLowerCase()));
      sec("scope", R([{type: "library"}, {type: "web"}, {type: "vault"}], a => [ctxLabel(a).title, ctxLabel(a).sub]).map(a => item(a))
        .concat(fits("collections", "tags") ? [{icon: "tag", title: "Collections…", sub: "Zotero tags: pick one or several", acc: S.ctx.filter(a => a.type === "collection").length ? `<span>${S.ctx.filter(a => a.type === "collection").length} added</span>` : "",
          actions: [{label: "Choose collections", icon: "tag", run: later(() => openPalette(collectionsProvider()))}]}] : []));
      sec("contexts", R(S.wss, w => [w.title, (w.tags || []).join(" ")]).map(w => item({type: "context", id: w.id}, {actions: [
          {label: "Edit its sources", icon: "books", key: "⌘↵", run: later(() => openPalette(sourcesProvider("", w.id)))},
          {label: "Rename…", icon: "edit", key: "⇧↵", run: () => renameCtx(w.id)}]}))
        .concat(fits("new context") ? [{icon: "plus", title: "New context…", sub: "A named set of sources, with its own memory", actions: [{label: "Create", icon: "plus", run: () => openWsSheet()}]}] : []));
      sec("instructions", R(S.prompts, p => [p.name, p.body]).map(p => item({type: "prompt", id: p.id}, {sub: promptSub(p), actions: [
          {label: "Edit…", icon: "edit", key: "⌘↵", run: () => openPromptSheet(p.id)}]}))
        .concat(fits("new persistent instruction") ? [{icon: "plus", title: "New persistent instruction…", sub: "Written like a skill.md", actions: [{label: "Write", icon: "edit", run: () => openPromptSheet()}]}] : [])
        .concat(fits("import skill") ? [{icon: "import", title: "Import skill…", sub: "A .md file, e.g. a Claude skill's SKILL.md", actions: [{label: "Choose a file", icon: "import", run: () => $("skillIn").click()}]}] : []));
      const att = fits("attach a file", "file") ? [{icon: "doc", title: "Attach a file…", sub: "Any text or Markdown file, or a PDF (or drop it on the conversation)", actions: [{label: "Choose", icon: "plus", run: () => { $("fileIn").click(); }}]}] : [];
      if (q.length >= 2 && (!only || only === "attachments")) {
        try {
          const notes = await api(`/api/vault/search?q=${encodeURIComponent(q)}`, {quiet: true});
          att.push(...notes.map(n => item({type: "note", path: n.path, title: n.title}, {sub: "Obsidian note · " + n.why, actions: [{label: "Open in Obsidian", icon: "external", key: "⌘↵", run: () => { location.href = noteUrl(n.path); }}]})));
        } catch (e) { att.push({icon: "note", title: "Obsidian notes", sub: e.message, actions: []}); }
      } else if (only === "attachments" && !q) att.push({icon: "note", title: "Type to find Obsidian notes", sub: "By name or by what they say", actions: []});
      sec("attachments", att);
      sec("others", R(S.convs.filter(c => c.id !== S.conv && !c.deleted), c => [c.title]).slice(0, q ? 12 : 6).map(c => item({type: "conversation", id: c.id}, {sub: fmtTime(c.last || c.created)})));
      return out;
    },
    empty: q => `Nothing matches “${q}”.`,
  };
}
function promptSub(p) {
  const fm = (p.body || "").match(/^---\s*\n([\s\S]*?)\n---/), d = fm && fm[1].match(/^description:\s*(.+)$/m);
  return d ? d[1].trim() : (p.body || "").replace(/^---[\s\S]*?\n---/, "").split("\n").map(l => l.replace(/^#+\s*/, "").trim()).find(Boolean) || "";
}
/* collections: Zotero tags, attached to a conversation one or several at a time */
function collectionsProvider() {
  const on = t => S.ctx.some(a => a.type === "collection" && a.id === t);
  return {
    placeholder: "Collections (your Zotero tags): ⌘-click or ⇧↑↓ to pick several", icon: "tag", debounce: 100,
    scope: S.conv ? "→ this conversation" : "→ the new conversation",
    async search(q) {
      if (!S.tags) { try { S.tags = (await api("/api/tags")).tags; } catch (e) { return [{sec: e.message}]; } }
      q = q.trim().toLowerCase();
      const attached = S.tags.filter(t => on(t.tag)), rest = S.tags.filter(t => !on(t.tag) && (!q || t.tag.toLowerCase().includes(q)));
      const item = t => ({icon: "tag", title: t.tag, sel: t.tag, acc: (on(t.tag) ? CHECK() : "") + `<span>${esc(t.numItems ?? "")}</span>`,
        actions: [{label: on(t.tag) ? "Remove from this conversation" : "Add to this conversation", icon: on(t.tag) ? "minus" : "plus",
          run: async () => { on(t.tag) ? await removeCtx({type: "collection", id: t.tag}) : await addCtx({type: "collection", id: t.tag}); return "keep"; }}]});
      const out = [];
      const att = attached.filter(t => !q || t.tag.toLowerCase().includes(q));
      if (att.length) out.push({sec: "In this conversation"}, ...att.map(item));
      if (rest.length) out.push({sec: "Collections"}, ...rest.slice(0, 150).map(item));
      return out;
    },
    many: items => {
      const tags = items.map(i => i.sel), add = tags.filter(t => !on(t)), rem = tags.filter(on);
      return [
        ...(add.length ? [{label: `Add ${add.length} collection${add.length > 1 ? "s" : ""}`, icon: "plus", run: async () => { await setCtx([...S.ctx, ...add.map(t => ({type: "collection", id: t}))]); ok(`Added ${add.length} collection${add.length > 1 ? "s" : ""}.`); return "keep"; }}] : []),
        ...(rem.length ? [{label: `Remove ${rem.length} collection${rem.length > 1 ? "s" : ""}`, icon: "minus", key: "⌥↵", run: async () => { await setCtx(S.ctx.filter(a => !(a.type === "collection" && rem.includes(a.id)))); ok(`Removed ${rem.length} collection${rem.length > 1 ? "s" : ""}.`); return "keep"; }}] : []),
      ];
    },
    empty: q => `No collection matches “${q}”.`,
  };
}

/* ---------- sources palette: search with /author: /year: /title: /collection: /type:, pick several, act on all ---------- */
const FILTER_HINT = "/author: /year: /title: /collection: /type:";
function sourcesProvider(initial = "", wid = null) {
  let W = S.wss.find(w => w.id === (wid || firstCtx()));
  let mode = S.pickFor || (S.screen === "voice" && S.voiceEdit ? "voice" : W ? "context" : "conv");
  const target = () => ({sheet: "the new context", voice: S.voiceEdit && `the voice ${S.voiceEdit.name}`, context: W && `“${W.title}”`, conv: "this conversation"}[mode]);
  const members = () => mode === "sheet" ? new Set(S.picked.map(x => x.key)) : mode === "voice" ? new Set((S.voiceEdit.works || []).map(w => w.key))
    : mode === "context" && S.items[W.id] ? new Set(S.items[W.id].items.map(x => x.key)) : new Set();
  const known = new Map();  // key → item, for acting on several
  const change = async (keys, add) => {
    if (!keys.length) return;
    if (mode === "sheet") { if (add) keys.forEach(k => { if (!S.picked.some(x => x.key === k)) S.picked.push(known.get(k)); }); else S.picked = S.picked.filter(x => !keys.includes(x.key)); renderPicked(); previewWs(); }
    else if (mode === "voice") { for (const k of keys) await voiceWork(k, add); }
    else if (mode === "context") await wsSources(add ? {add: keys} : {remove: keys}, W.id);
    else if (add) {  // no context yet: make one, named after the conversation, and attach it
      const name = (cur() && cur().title !== "New conversation" && cur().title) || "Sources";
      try {
        const r = await api("/api/workspaces", {method: "POST", body: JSON.stringify({title: name, tags: [], items: keys})});
        await loadContexts(); await addCtx({type: "context", id: r.id}, true);
        W = S.wss.find(w => w.id === r.id); mode = "context"; await ctxItems(W.id, true);
        ok(`Made the context “${name}” for this conversation's sources. Rename it any time.`, true);
      } catch (e) { errN(e.message); }
    }
  };
  const itemOf = it => {
    known.set(it.key, it);
    const inside = members().has(it.key), acts = [];
    if (mode !== "conv" || !inside) acts.push({label: inside ? `Remove from ${target()}` : `Add to ${target()}`, icon: inside ? "minus" : "plus", run: async () => { await change([it.key], !inside); return "keep"; }});
    acts.push({label: "Open the PDF", icon: "pdf", key: "⌘↵", run: () => openPdf(it.key)});
    acts.push({label: "Show in Zotero", icon: "reveal", key: "⇧↵", run: () => { location.href = `zotero://select/library/items/${it.key}`; }});
    acts.push({label: "Copy item key", icon: "copy", key: "⌥↵", run: () => { navigator.clipboard && navigator.clipboard.writeText(it.key); ok(`Copied ${it.key}.`); }});
    return {icon: "books", title: `${it.authors || "—"} (${it.year || "n.d."}) ${it.title}`, sel: it.key,
      sub: it.via === "tag" ? `via collection${(it.tags || []).length ? ": " + it.tags.join(", ") : ""}` : it.type || "",
      acc: inside ? CHECK() : "", actions: acts};
  };
  return {
    placeholder: `Search your library · ${FILTER_HINT}` + (mode === "context" ? " · # for collections" : ""),
    icon: "books", initial, debounce: 220, scope: `→ ${target()}`,
    async search(q) {
      q = q.trim();
      if (mode === "context") await ctxItems(W.id);
      if (q.startsWith("#")) {
        if (mode !== "context") return [{sec: "Collections belong to a context here; use Collections… to add them to the conversation"}];
        if (!S.tags) { try { S.tags = (await api("/api/tags")).tags; } catch (e) { S.tags = []; } }
        const t = q.slice(1).toLowerCase(), curT = S.items[W.id].rule.tags || [];
        const list = (S.tags || []).filter(x => x.tag.toLowerCase().includes(t)).slice(0, 40);
        if (/[*?]/.test(t)) list.unshift({tag: q.slice(1), numItems: "pattern"});
        return [{sec: `Collections in ${target()}`}, ...list.map(x => {
          const on = curT.includes(x.tag);
          return {icon: "tag", title: x.tag, acc: (on ? CHECK() : "") + `<span>${esc(x.numItems ?? "")}</span>`,
            actions: [{label: on ? "Remove the collection" : "Add the collection", icon: on ? "minus" : "plus",
              run: async () => { await wsSources({tags: on ? curT.filter(y => y !== x.tag) : [...curT, x.tag]}, W.id); return "keep"; }}]};
        })];
      }
      if (!q) {
        const out = [], cited = citedInConversation().sources;
        if (cited.length && mode !== "sheet" && mode !== "voice") out.push({sec: "Citations"}, ...cited.map(itemOf));
        const now = mode === "sheet" ? S.picked : mode === "voice" ? S.voiceEdit.works : mode === "context" && S.items[W.id] ? S.items[W.id].items : [];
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
      const remA = rem.length && mode !== "conv" ? {label: `Remove ${n(rem)} from ${target()}`, icon: "minus", run: async () => { await change(rem, false); return "keep"; }} : null;
      const addA = add.length ? {label: `Add ${n(add)} to ${target()}`, icon: "plus", run: async () => { await change(add, true); return "keep"; }} : null;
      const both = (rem.length >= add.length ? [remA, addA] : [addA, remA]).filter(Boolean);
      if (both[1]) both[1].key = "⌥↵";
      return [...both, {label: `Copy ${n(keys)}' keys`, icon: "copy", key: "⇧↵", run: () => { navigator.clipboard && navigator.clipboard.writeText(keys.join(" ")); ok(`Copied ${keys.length} keys.`); }}];
    },
    empty: q => q ? `No items match “${q}”.` : `Type to search your library. Narrow it with ${FILTER_HINT}, e.g. “/author: guattari /year: 1980”.`,
  };
}
/* skills (.md) imported as persistent instructions */
async function importSkills(files) {
  for (const f of files) {
    try {
      const text = await f.text();
      const fm = text.match(/^---\s*\n([\s\S]*?)\n---/);
      let name = "";
      if (fm) { const m = fm[1].match(/^name:\s*(.+)$/m); if (m) name = m[1].trim().replace(/^["']|["']$/g, ""); }
      if (!name) { const h = text.match(/^#\s+(.+)$/m); name = h ? h[1].trim() : f.name.replace(/\.(md|markdown|txt)$/i, ""); }
      if (/^skill$/i.test(name)) name = "Imported skill";
      const p = await api("/api/prompts", {method: "POST", body: JSON.stringify({name, body: text})});
      await loadPrompts(); await addCtx({type: "prompt", id: p.id}, true);
      ok(`Imported “${name}” as a persistent instruction and added it to this conversation.`, true);
    } catch (e) { errN(`Couldn't import ${f.name}: ${e.message}`); }
  }
}
$("skillIn").addEventListener("change", async e => { await importSkills([...e.target.files]); e.target.value = ""; });
async function openPdf(key) {
  try { const d = await api(`/api/items/${key}/pdf`, {quiet: true}); location.href = d.attachment ? `zotero://open-pdf/library/items/${d.attachment}` : `zotero://select/library/items/${key}`; if (!d.attachment) notice("This item has no PDF on this Mac; showing it in Zotero.", {level: "warn"}); }
  catch (e) { errN(e.message); }
}

/* =====================================================================
   layout: sections and groups reorder by dragging, fold on click; panes resize, hide, swap
   ===================================================================== */
const defaultLayout = () => ({left: [], right: [], closed: {}, leftw: 270, rightw: 330, noleft: false, noright: false, swap: false});
function applyLayout() {
  const L = S.prefs.layout;
  const ls = $("lsections");
  L.left.forEach(k => { const el = ls.querySelector(`[data-sect="${k}"]`); if (el) ls.appendChild(el); });
  document.querySelectorAll("[data-sect],[data-grp]").forEach(el => el.classList.toggle("closed", !!L.closed[el.dataset.sect || el.dataset.grp]));
  document.documentElement.style.setProperty("--leftw", L.leftw + "px");
  document.documentElement.style.setProperty("--rightw", L.rightw + "px");
  document.body.classList.toggle("noleft", L.noleft); document.body.classList.toggle("noright", L.noright);
  document.body.classList.remove("swap");
}
let layoutT;
function saveLayout() { clearTimeout(layoutT); layoutT = setTimeout(() => api("/api/ui", {method: "POST", body: JSON.stringify({key: "layout", value: S.prefs.layout}), quiet: true}).catch(() => {}), 400); }
function togglePane(which) { const L = S.prefs.layout; L["no" + which] = !L["no" + which]; applyLayout(); saveLayout(); }
function setupDrag(container, sel, attr, listKey) {
  container.querySelectorAll(sel).forEach(el => {
    const head = el.firstElementChild;
    head.draggable = true;
    head.addEventListener("click", e => { if (e.target.closest("button")) return; const k = el.dataset[attr]; S.prefs.layout.closed[k] = !S.prefs.layout.closed[k]; el.classList.toggle("closed", S.prefs.layout.closed[k]); saveLayout(); });
    head.addEventListener("dragstart", e => { S.dragging = el; e.dataTransfer.effectAllowed = "move"; e.dataTransfer.setData("text/plain", el.dataset[attr]); });
    el.addEventListener("dragover", e => { if (S.dragging && S.dragging !== el && S.dragging.parentElement === el.parentElement) { e.preventDefault(); el.classList.add("dragover"); } });
    el.addEventListener("dragleave", () => el.classList.remove("dragover"));
    el.addEventListener("drop", e => {
      e.preventDefault(); el.classList.remove("dragover");
      if (!S.dragging || S.dragging === el) return;
      el.parentElement.insertBefore(S.dragging, el);
      S.prefs.layout[listKey] = [...container.querySelectorAll(sel)].map(x => x.dataset[attr]);
      S.dragging = null; saveLayout();
    });
    head.addEventListener("dragend", () => { S.dragging = null; });
  });
}
function setupResizers() {
  const drag = (handle, which) => handle.addEventListener("mousedown", e => {
    e.preventDefault(); handle.classList.add("drag");
    const L = S.prefs.layout, startX = e.clientX, start = L[which + "w"];
    const leftSide = which === "left";  // is this pane on the left edge of the window?
    const move = ev => {
      const d = (ev.clientX - startX) * (leftSide ? 1 : -1);
      L[which + "w"] = Math.max(which === "left" ? 190 : 250, Math.min(which === "left" ? 480 : 560, start + d));
      document.documentElement.style.setProperty(`--${which}w`, L[which + "w"] + "px");
    };
    const up = () => { handle.classList.remove("drag"); removeEventListener("mousemove", move); removeEventListener("mouseup", up); saveLayout(); };
    addEventListener("mousemove", move); addEventListener("mouseup", up);
  });
  drag($("lr"), "left"); drag($("rr"), "right");
}

/* =====================================================================
   appearance
   ===================================================================== */
function applyAccent(hex) {
  S.accent = hex;
  const n = parseInt(hex.slice(1), 16), lum = (0.299 * (n >> 16) + 0.587 * ((n >> 8) & 255) + 0.114 * (n & 255)) / 255;
  document.documentElement.style.setProperty("--accent", hex);
  document.documentElement.style.setProperty("--on-accent", lum > 0.66 ? "#1d1d1f" : "#ffffff");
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
const SIZES = {small: "13px", medium: "15px", large: "17px"};   // the transcript's text
const WIDTHS = {narrow: "640px", wide: "900px"};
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
/* interface font; and the transcript's font, text size and width */
function applyFont(f, size, resp, width) {
  S.font = f || "system"; S.fontSize = size || "medium"; S.respFont = resp || "match"; S.width = width || "narrow";
  document.body.style.fontFamily = FONTS[S.font] || FONTS.system;
  const log = document.getElementById("log");
  if (log) {
    log.style.setProperty("--resp-font", S.respFont === "match" ? "inherit" : FONTS[S.respFont]);
    log.style.setProperty("--resp-size", SIZES[S.fontSize]);
    log.style.setProperty("--log-width", WIDTHS[S.width]);
  }
  $("prefFont").value = S.font; $("prefRespFont").value = S.respFont; $("prefSize").value = S.fontSize; $("prefWidth").value = S.width;
}
async function setFont(change) {
  applyFont(change.font ?? S.font, change.font_size ?? S.fontSize, change.response_font ?? S.respFont, change.transcript_width ?? S.width);
  try { await api("/api/appearance", {method: "POST", body: JSON.stringify(change), quiet: true}); } catch (e) { errN(e.message); }
}
$("prefFont").addEventListener("change", e => setFont({font: e.target.value}));
$("prefRespFont").addEventListener("change", e => setFont({response_font: e.target.value}));
$("prefSize").addEventListener("change", e => setFont({font_size: e.target.value}));
$("prefWidth").addEventListener("change", e => setFont({transcript_width: e.target.value}));
/* the app icon: a color and a font (the Mac app redraws its Dock icon from these) */
const ICON_COLORS = [["Oxblood", "#7a2a24"], ["Ink", "#1f2a44"], ["Forest", "#2f4a3a"], ["Graphite", "#2b2b2e"], ["Ochre", "#9a6a1f"], ["Plum", "#4a2a4a"], ["Accent", "accent"]];
const ICON_FONTS = {system: ["System", FONTS.system], serif: ["Serif", '"EB Garamond Ibid", "EB Garamond", "Iowan Old Style", serif'], rounded: ["Rounded", FONTS.rounded], mono: ["Monospaced", FONTS.mono]};
const iconTile = (color, font) => `<span class="appicon" style="background:${color === "accent" ? "var(--accent)" : color};font-family:${ICON_FONTS[font][1].replace(/"/g, "'")}"><i></i><b>Ibid.</b><i></i></span>`;
function renderIconChoices() {
  const c = S.iconColor || "#7a2a24", f = S.iconFont || "serif";
  $("iconColors").innerHTML = ICON_COLORS.map(([n, h]) => `<button class="${h === c ? "on" : ""}" aria-label="${n}" aria-pressed="${h === c}" onclick="setIcon({icon_color:'${h}'})">${iconTile(h, f)}${n}</button>`).join("");
  $("iconFonts").innerHTML = Object.entries(ICON_FONTS).map(([k, [n]]) => `<button class="${k === f ? "on" : ""}" aria-label="${n}" aria-pressed="${k === f}" onclick="setIcon({icon_font:'${k}'})">${iconTile(c, k)}${n}</button>`).join("");
}
async function setIcon(change) {
  if (change.icon_color) S.iconColor = change.icon_color;
  if (change.icon_font) S.iconFont = change.icon_font;
  renderIconChoices();
  try { await api("/api/appearance", {method: "POST", body: JSON.stringify(change), quiet: true}); } catch (e) { errN(e.message); }
}
$("voiceSearches").addEventListener("change", async e => {
  const n = parseInt(e.target.value, 10);
  try { await api("/api/appearance", {method: "POST", body: JSON.stringify({voice_searches: n})}); ok(`Voice profiles: ${n} searches per round.`); } catch (x) { errN(x.message); }
});
async function setAccent(h) { applyAccent(h); try { await api("/api/appearance", {method: "POST", body: JSON.stringify({accent: h}), quiet: true}); } catch (e) { errN(e.message); } }
const NPOS = [["top-left", "Top left"], ["top-center", "Top center"], ["top-right", "Top right"], ["middle-center", "Middle center"]];
function applyNotices(pos) {
  S.notices = NPOS.some(([k]) => k === pos) ? pos : "top-right";
  NPOS.forEach(([k]) => document.body.classList.toggle("notices-" + k, k === S.notices));
  $("nposBox").innerHTML = NPOS.map(([k, l]) => `<label class="chk"><input type="radio" name="npos" value="${k}" ${k === S.notices ? "checked" : ""}> ${l}</label>`).join("");
}
$("nposBox").addEventListener("change", async e => { applyNotices(e.target.value); try { await api("/api/appearance", {method: "POST", body: JSON.stringify({notices: e.target.value}), quiet: true}); notice(`Notices now appear ${e.target.value.replace("-", " ")}.`, {force: true}); } catch (x) { errN(x.message); } });
document.querySelectorAll("input[name=nmode]").forEach(r => r.addEventListener("change", async () => {
  S.prefs.notices_mode = r.value;
  try { await api("/api/ui", {method: "POST", body: JSON.stringify({key: "notices_mode", value: r.value}), quiet: true}); notice(r.value === "verbose" ? "Verbose notices: every action is confirmed." : "Minimal notices: only what you need.", {force: true}); } catch (e) { errN(e.message); }
}));

/* =====================================================================
   text and messages
   ===================================================================== */
function md(text, rid) {
  let h = esc(text);
  h = h.replace(/\*\*(.+?)\*\*/g, "<b>$1</b>").replace(/(^|[^*])\*([^*\n]+)\*/g, "$1<i>$2</i>");
  h = h.replace(/\[\[([^\]|#]+)(?:#([^\]|]+))?\]\]/g, (m, t, hd) => `<a class="notelink" onclick="openNote('${rid}', this.dataset.t)" data-t="${t}" data-tip="Your note${hd ? " · " + hd : ""}">${icon("note", 13).replace("<svg ", '<svg style="display:inline;vertical-align:-2px" ')} ${t}</a>`);
  // "(Goffman & Lemert 2007, p. 78) [EFAFL2VK]": the citation itself becomes the link; the item keys are dropped.
  h = h.replace(/\(([^()<>]{3,200})\)((?:\s*\[[A-Z0-9]{8}\])+)/g, (m, cite, keys) => {
    const k = keys.match(/[A-Z0-9]{8}/)[0], pm = [...cite.matchAll(/\bpp?\.\s*(\d+)/g)].pop();
    return `<a class="cite" data-rid="${rid}" data-key="${k}" data-page="${pm ? pm[1] : ""}" onclick="showSources('${rid}','${k}')">(${cite})</a>`;
  });
  // A key on its own (no citation before it) stays a small link.
  h = h.replace(/\[([A-Z0-9]{8})\]/g, (m, k, off, all) => {
    const before = all.slice(Math.max(0, off - 70), off).split("]").pop();
    const pm = [...before.matchAll(/\bpp?\.\s*(\d+)/g)].pop();
    return `<a class="cite bare" data-rid="${rid}" data-key="${k}" data-page="${pm ? pm[1] : ""}" onclick="showSources('${rid}','${k}')" data-tip="Source">(source)</a>`;
  });
  return h.split(/\n{2,}/).map(p => `<p dir="auto">${p.replace(/\n/g, "<br>")}</p>`).join("");
}
function fmtTime(ts) {
  const d = new Date(ts * 1000), now = new Date();
  if (d.toDateString() === now.toDateString()) return d.toLocaleTimeString([], {hour: "2-digit", minute: "2-digit"});
  const y = new Date(now); y.setDate(now.getDate() - 1);
  if (d.toDateString() === y.toDateString()) return "Yesterday";
  return d.toLocaleDateString([], {day: "numeric", month: "short"});
}
const fmtFull = ts => new Date(ts * 1000).toLocaleString([], {day: "numeric", month: "short", hour: "2-digit", minute: "2-digit"});
const fmtDur = s => s < 90 ? Math.round(s) + " s" : s < 5400 ? Math.round(s / 60) + " min" : (s / 3600).toFixed(1) + " h";
const initials = t => (t || "?").split(/\s+/).filter(Boolean).slice(0, 2).map(w => w[0]).join("").toUpperCase();
let lastTs = 0;
function addRow(role, html, ts) {
  if (ts && ts - lastTs > 3600) $("log").insertAdjacentHTML("beforeend", `<div class="stamp">${esc(fmtFull(ts))}</div>`);
  if (ts) lastTs = ts;
  const row = document.createElement("div");
  row.className = "row " + (role === "user" ? "me" : "them");
  row.innerHTML = `<div class="bubble">${html}</div><div class="meta"></div><div class="memchips"></div>`;
  $("log").appendChild(row); scrollDown();
  return row;
}
function scrollDown() { const l = $("log"); l.scrollTop = l.scrollHeight; }
function metaHtml(run, rid) {
  if (!run) return "";
  const n = (run.sources || []).length, nn = (run.notes || []).length;
  return n || nn ? `<a onclick="showSources('${rid}')">${n ? `${n} source${n > 1 ? "s" : ""}` : ""}${n && nn ? " + " : ""}${nn ? `${nn} note${nn > 1 ? "s" : ""}` : ""}</a> · ${run.searches ?? 0} searches${run.duration_s ? " · " + run.duration_s + " s" : ""}` : "";
}
function addAnswer(content, run, ts, id) {
  const rid = id || "m" + Math.random().toString(36).slice(2, 8);
  S.runs[rid] = run;
  const row = addRow("assistant", md(content, rid), ts);
  row.dataset.mid = id || ""; row.dataset.rid = rid;
  if (run && run.voice) voiceLabel(row, run.voice.id, run.voice);
  row.querySelector(".meta").innerHTML = metaHtml(run, rid);
  renderChips(row);
  return row;
}
function typeOut(row, text, rid) {
  return new Promise(res => {
    const bubble = row.querySelector(".bubble"), parts = text.split(/(\s+)/);
    let i = 0, stop = false;
    bubble.onclick = () => { stop = true; };
    const step = () => {
      if (stop || i >= parts.length || !row.isConnected) {
        bubble.innerHTML = md(text, rid); bubble.onclick = null;
        const shown = bubble.innerText.replace(/\s+/g, "").length, want = text.replace(/\[|\]|\*|\s+/g, "").length;
        clog("render.answer", {chars: text.length, connected: row.isConnected, shownRatio: want ? +(shown / want).toFixed(2) : 1}, row.isConnected && shown < want * 0.8 ? "error" : "info");
        return res();
      }
      i = Math.min(parts.length, i + 2);
      bubble.innerHTML = md(parts.slice(0, i).join(""), rid);
      bubble.lastElementChild && bubble.lastElementChild.classList.add("caret");
      scrollDown(); setTimeout(step, 38);
    };
    step();
  });
}
function renderChips(row) {
  const mid = row.dataset.mid; if (!mid) return;
  const list = S.memory.filter(m => m.origin && m.origin.message_id === mid);
  row.querySelector(".memchips").innerHTML = list.map(m => {
    const needs = m.state === "proposed" && NEEDS_APPROVAL.includes(m.provenance);
    const label = m.state === "approved" ? "Saved to memory" : m.state === "archived" ? "Archived" : needs ? "Remember this?" : "Noted (unreviewed)";
    return `<div class="chip ${m.state}" dir="auto">${icon("bookmark", 14)}<span>${label} · ${esc(PROV[m.provenance])}: <b>${esc(m.text)}</b></span>
      <span class="acts">${m.state === "proposed" ? `<button class="ib" data-tip="Approve" onclick="memSet('${m.id}',{state:'approved'})">${icon("check", 14)}</button>` : ""}
      ${m.state !== "archived" ? `<button class="ib" data-tip="Discard (archive)" onclick="memSet('${m.id}',{state:'archived'})">${icon("x", 14)}</button>` : ""}</span></div>`;
  }).join("");
}
function renderAllChips() { document.querySelectorAll("#log .row.them").forEach(renderChips); }

/* =====================================================================
   context: what a conversation draws on
   ===================================================================== */
const KIND = {
  library: {icon: "library", title: "Library", sub: "Your whole Zotero library"},
  web: {icon: "globe", title: "Web", sub: "Ibid. may search the web"},
  vault: {icon: "note", title: "Obsidian vault", sub: "Your notes, searched as needed"},
};
const sameAtt = (x, a) => x.type === a.type && (x.id || x.path || "") === (a.id || a.path || "");
const firstCtx = () => (S.ctx.find(a => a.type === "context" && S.wss.some(w => w.id === a.id)) || {}).id;
function ctxLabel(a) {
  if (KIND[a.type]) return {...KIND[a.type]};
  if (a.type === "context") { const w = S.wss.find(w => w.id === a.id); return {icon: "folder", title: w ? w.title : "A deleted context", sub: w ? `Context · ${w.n_items} sources · its memory and earlier conversations` : ""}; }
  if (a.type === "collection") return {icon: "tag", title: a.id, sub: "Collection (Zotero tag)"};
  if (a.type === "conversation") { const c = S.convs.find(c => c.id === a.id); return {icon: "chat", title: c ? c.title : "A conversation", sub: "Other conversation · Ibid. can read it in full"}; }
  if (a.type === "prompt") { const p = S.prompts.find(p => p.id === a.id); return {icon: "sparkle", title: p ? p.name : "A deleted instruction", sub: p ? promptSub(p) || "Persistent instruction" : ""}; }
  if (a.type === "note") return {icon: "note", title: a.title || a.path, sub: "Obsidian note · " + (a.path || "")};
  if (a.type === "file") return {icon: "doc", title: a.name || "Attachment", sub: "Attachment · read with each question"};
  return {icon: "layers", title: a.type, sub: ""};
}
function ctxSummary(ctx) { return (ctx || []).map(a => ctxLabel(a).title).join(" · ") || "Nothing in the environment"; }
async function setCtx(next) {
  S.ctx = next;
  if (S.conv) {
    try { await api(`/api/conversations/${S.conv}`, {method: "PATCH", body: JSON.stringify({context: next}), quiet: true}); const c = cur(); if (c) c.context = next; }
    catch (e) { return errN(e.message); }
  }
  topbar(); renderContextTab(); renderConvs(); loadMemory();
  if (S.insp === "sources") renderSourcesTab();
}
async function addCtx(a, quiet) { if (S.ctx.some(x => sameAtt(x, a))) return; await setCtx([...S.ctx, a]); if (!quiet) ok(`Added: ${ctxLabel(a).title}.`); }
async function removeCtx(a) { await setCtx(S.ctx.filter(x => !sameAtt(x, a))); ok(`Removed: ${ctxLabel(a).title}.`); }
function removeCtxAt(i) { const a = S.ctx[i]; if (a) removeCtx(a); }
async function loadContexts() { try { S.wss = await api("/api/workspaces", {quiet: true}); } catch (e) {} }
async function loadPrompts() { try { S.prompts = await api("/api/prompts", {quiet: true}); } catch (e) {} }
async function ctxItems(wid, force) {
  if (force || !S.items[wid]) { try { S.items[wid] = await api(`/api/workspaces/${wid}/items`, {quiet: true}); } catch (e) { S.items[wid] = null; } }
  return S.items[wid];
}
async function renameCtx(wid) {
  const w = S.wss.find(x => x.id === wid); const t = prompt("Context name", w ? w.title : ""); if (!t || !t.trim()) return;
  try { await api(`/api/workspaces/${wid}`, {method: "PATCH", body: JSON.stringify({title: t}), quiet: true}); await loadContexts(); topbar(); renderContextTab(); renderConvs(); ok(`Context renamed to “${t.trim()}”.`); }
  catch (e) { errN(e.message); }
}
/* attach files: picker or drop */
async function attachFile(f) {
  if (f.size > 25e6) return warnN(`“${f.name}” is over 25 MB.`);
  const pdf = /\.pdf$/i.test(f.name) || f.type === "application/pdf";
  let body;
  if (pdf) { const buf = new Uint8Array(await f.arrayBuffer()); let bin = ""; for (let i = 0; i < buf.length; i += 0x8000) bin += String.fromCharCode.apply(null, buf.subarray(i, i + 0x8000)); body = {name: f.name, base64: btoa(bin)}; }
  else body = {name: f.name, text: await f.text()};
  try { const a = await api("/api/files", {method: "POST", body: JSON.stringify(body)}); await addCtx({type: "file", id: a.id, name: a.name}, true); ok(`Attached “${a.name}” (${a.chars.toLocaleString()} characters).`, true); }
  catch (e) { errN(e.message); }
}
$("fileIn").addEventListener("change", async e => { for (const f of [...e.target.files]) await attachFile(f); e.target.value = ""; });
$("main").addEventListener("dragover", e => { if ([...(e.dataTransfer.types || [])].includes("Files")) { e.preventDefault(); $("main").classList.add("dropping"); } });
$("main").addEventListener("dragleave", e => { if (!e.relatedTarget || !$("main").contains(e.relatedTarget)) $("main").classList.remove("dropping"); });
$("main").addEventListener("drop", async e => { if (!e.dataTransfer.files.length) return; e.preventDefault(); $("main").classList.remove("dropping"); for (const f of [...e.dataTransfer.files]) await attachFile(f); });
/* prompts: skill.md-style instructions */
const PROMPT_TEMPLATE = "---\nname: \ndescription: When these instructions apply\n---\n\n# Instructions\n\n- ";
function openPromptSheet(id) {
  const p = id ? S.prompts.find(p => p.id === id) : null;
  S.promptEdit = p ? p.id : null;
  $("prTitle").textContent = p ? "Edit persistent instruction" : "New persistent instruction";
  $("prName").value = p ? p.name : ""; $("prBody").value = p ? p.body : PROMPT_TEMPLATE;
  $("prDelete").style.display = p ? "" : "none";
  openModal("promptSheet");
}
async function savePrompt() {
  const name = $("prName").value.trim(); if (!name) { $("prName").focus(); return warnN("Give it a name."); }
  const editing = S.promptEdit;
  try {
    const body = JSON.stringify({name, body: $("prBody").value});
    const p = editing ? await api(`/api/prompts/${editing}`, {method: "PUT", body}) : await api("/api/prompts", {method: "POST", body});
    closeModal(); await loadPrompts();
    if (!editing) await addCtx({type: "prompt", id: p.id}, true); else { renderContextTab(); topbar(); }
    ok(editing ? `“${name}” saved.` : `Persistent instruction “${name}” created and added to this conversation.`, true);
  } catch (e) { errN(e.message); }
}
async function deletePrompt() {
  const id = S.promptEdit, p = S.prompts.find(x => x.id === id); if (!p || !confirm(`Delete the persistent instruction “${p.name}”? Conversations that use it stop following it.`)) return;
  try { await api(`/api/prompts/${id}`, {method: "DELETE", quiet: true}); closeModal(); await loadPrompts();
    if (S.ctx.some(a => a.type === "prompt" && a.id === id)) await setCtx(S.ctx.filter(a => !(a.type === "prompt" && a.id === id))); else renderContextTab();
    ok(`“${p.name}” deleted.`, true); } catch (e) { errN(e.message); }
}
$("promptSheet").addEventListener("keydown", e => { if (e.key === "Enter" && (e.metaKey || e.ctrlKey)) { e.preventDefault(); savePrompt(); } });

/* =====================================================================
   left pane: conversations only — pinned first; archive hidden above the top, as in Telegram
   ===================================================================== */
const cur = () => S.convs.find(c => c.id === S.conv);
const VIEW = () => {
  const v = (S.prefs.convview = {sort: "new", group: "", voice: "*", ...(S.prefs.convview || {})});
  if (v.group === true) v.group = "context"; if (v.group === false) v.group = "";
  return v;
};
function setView(ch) { Object.assign(VIEW(), ch); renderConvs(); api("/api/ui", {method: "POST", body: JSON.stringify({key: "convview", value: VIEW()}), quiet: true}).catch(() => {}); }
async function loadConvs() { try { S.convs = await api("/api/conversations", {quiet: true}); } catch (e) {} renderConvs(); topbar(); trashBadge(); }
const convTime = c => c.last || c.created || 0;
function groupOf(c, by) {
  if (by === "voice") { const v = (c.controls || {}).voice; return v ? voiceName(v) : "Neutral"; }
  const a = (c.context || []).find(x => x.type === "context") || (c.context || []).find(x => x.type === "collection") || (c.context || [])[0];
  return a ? ctxLabel(a).title : "No environment";
}
S.numbered = [];
function convRow(c) {
  const n = S.numbered.length < 9 ? S.numbered.push(c.id) : 0;
  return `<div class="row-i conv ${S.conv === c.id ? "on" : ""}" role="button" tabindex="0" onclick="openConv('${c.id}')" oncontextmenu="convMenu(event,'${c.id}')">
    ${n ? `<kbd class="nh">⌘${n}</kbd>` : ""}${c.controls && c.controls.voice ? icon("voice", 14) : ""}<span class="t" dir="auto">${esc(c.title)}</span>
    <button class="ib more" aria-label="More" data-tip="More" onclick="event.stopPropagation();convMenu(event,'${c.id}')">${icon("more", 15)}</button></div>`;
}
function renderConvs() {
  if (S.ltab !== "conv" || !$("convs")) return;
  const V = VIEW();
  if (V.voice !== "*" && V.voice && !S.voices.some(v => v.id === V.voice)) V.voice = "*";
  S.numbered = [];
  if (S.trashOpen) return renderTrash();
  let list = S.convs.filter(c => !c.deleted && !!c.archived === !!S.archiveOpen);
  if (V.voice !== "*") list = list.filter(c => ((c.controls || {}).voice || "") === V.voice);
  list.sort((a, b) => (convTime(b) - convTime(a)) * (V.sort === "old" ? -1 : 1));
  const nArch = S.convs.filter(c => c.archived && !c.deleted).length;
  let html = S.archiveOpen
    ? `<div class="row-i archrow shown" role="button" tabindex="0" onclick="showArchive(false)">${icon("chev", 14).replace("<svg ", '<svg style="transform:rotate(90deg)" ')}<span class="t">Archived conversations</span><span class="n">${nArch}</span></div>`
    : nArch ? `<div class="row-i archrow ${S.archiveShown ? "shown" : ""}" role="button" tabindex="0" onclick="showArchive(true)" data-tip="Archived conversations">${icon("archive", 14)}<span class="t">Archived</span><span class="n">${nArch}</span></div>` : "";
  const pinned = S.archiveOpen ? [] : list.filter(c => c.pinned), rest = S.archiveOpen ? list : list.filter(c => !c.pinned);
  const closed = S.prefs.layout.closed;
  const head = (key, label, extra = "") => `<div class="sech ${closed[key] ? "closed" : ""}"><span class="lab" role="button" tabindex="0" onclick="foldSect('${key}')">${esc(label)}${icon("chev", 12)}</span>${extra}</div>`;
  const filtered = V.sort === "old" || V.group || V.voice !== "*";
  if (pinned.length) html += head("pinned", "Pinned") + (closed.pinned ? "" : pinned.map(convRow).join(""));
  if (!S.archiveOpen) html += head("recents", "Recents", `<button class="ib ${filtered ? "on" : ""}" aria-label="Sort, group and filter" data-tip="Sort, group and filter" onclick="event.stopPropagation();viewMenu(event)">${icon("filter", 14)}</button>`);
  if (S.archiveOpen || !closed.recents) {
    if (V.group) {
      const groups = new Map();
      rest.forEach(c => { const g = groupOf(c, V.group); if (!groups.has(g)) groups.set(g, []); groups.get(g).push(c); });
      for (const [g, l] of groups) html += `<div class="ghd" dir="auto"><span>${esc(g)}</span><span class="n">${l.length}</span></div>` + l.map(convRow).join("");
    } else html += rest.map(convRow).join("");
    if (!list.length) html += `<div class="empty-s">${S.archiveOpen ? "Nothing archived." : V.voice !== "*" ? "No conversations in this voice." : "No conversations yet."}</div>`;
  }
  $("convs").innerHTML = html;
}
function renderTrash() {
  const list = S.convs.filter(c => c.deleted).sort((a, b) => b.deleted - a.deleted);
  const left = c => Math.max(0, 30 - Math.floor((Date.now() / 1000 - c.deleted) / 86400));
  $("convs").innerHTML = `<div class="row-i archrow shown" role="button" tabindex="0" onclick="showTrash(false)">${icon("chev", 14).replace("<svg ", '<svg style="transform:rotate(90deg)" ')}<span class="t">Trash</span><span class="n">${list.length}</span></div>
    <div class="note" style="padding:2px 8px 6px">Deleted for good after 30 days. ${list.length ? `<a href="#" onclick="event.preventDefault();emptyTrash()">Empty now</a>` : ""}</div>` +
    (list.map(c => `<div class="row-i conv" role="button" tabindex="0" onclick="trashMenu(event,'${c.id}')" oncontextmenu="trashMenu(event,'${c.id}')"><span class="t" dir="auto">${esc(c.title)}</span><span class="n" data-tip="Days until it's deleted for good">${left(c)} d</span>
      <button class="ib more" aria-label="More" onclick="event.stopPropagation();trashMenu(event,'${c.id}')">${icon("more", 15)}</button></div>`).join("") || `<div class="empty-s">The trash is empty.</div>`);
}
function trashMenu(e, id) {
  showMenu(e, [["Restore", "refresh", async () => { await patchConv(id, {deleted: false}); trashBadge(); ok("Restored."); }],
    ["Delete for good…", "trash", async () => { if (!confirm("Delete this conversation for good? This can't be undone.")) return; try { await api(`/api/conversations/${id}`, {method: "DELETE", quiet: true}); await loadConvs(); ok("Deleted for good."); } catch (e) { errN(e.message); } }]]);
}
function showTrash(on) { if (on) leftTab("conv"); S.trashOpen = on; S.archiveOpen = false; renderConvs(); }
async function emptyTrash() {
  const n = S.convs.filter(c => c.deleted).length;
  if (!n) return notice("The trash is already empty.", {force: true});
  if (!confirm(`Delete ${n} conversation${n > 1 ? "s" : ""} for good? This can't be undone.`)) return;
  try { await api("/api/trash/empty", {method: "POST", quiet: true}); await loadConvs(); ok("Trash emptied.", true); } catch (e) { errN(e.message); }
}
async function trashConv(id) {
  const c = S.convs.find(c => c.id === id); if (!c) return;
  try { await patchConv(id, {deleted: true, pinned: false}); c.deleted = Date.now() / 1000; if (id === S.conv) newConv(); renderConvs(); trashBadge();
    ok(`Moved “${c.title}” to the trash. It's deleted for good after 30 days.`, true); } catch (e) { errN(e.message); }
}
function trashBadge() { const n = S.convs.filter(c => c.deleted).length, b = $("trashN"); if (b) { b.textContent = n || ""; b.style.display = n ? "" : "none"; } }
function foldSect(key) { const L = S.prefs.layout; L.closed[key] = !L.closed[key]; saveLayout(); renderConvs(); }
function viewMenu(e) {
  const V = VIEW();
  showMenu(e, ["Sort", ["Newest first", "chev", () => setView({sort: "new"}), V.sort !== "old"], ["Oldest first", "up", () => setView({sort: "old"}), V.sort === "old"],
    "-", "Group", ["None", "lines", () => setView({group: ""}), !V.group], ["By context", "folder", () => setView({group: "context"}), V.group === "context"], ["By voice", "voice", () => setView({group: "voice"}), V.group === "voice"],
    "-", "Show", ["All voices", "chat", () => setView({voice: "*"}), V.voice === "*"], ["Neutral only", "chat", () => setView({voice: ""}), V.voice === ""],
    ...S.voices.map(v => [`${v.name} only`, "voice", () => setView({voice: v.id}), V.voice === v.id])]);
}
function showArchive(on) { S.archiveOpen = on; S.archiveShown = on; S.trashOpen = false; renderConvs(); $("lsections").scrollTop = 0; }
/* the archive row hides above the list: scroll up past the top to reveal it, scroll down to hide it */
$("lsections").addEventListener("wheel", e => {
  if (S.archiveOpen || S.trashOpen || S.ltab !== "conv") return;
  if (e.deltaY < -4 && $("lsections").scrollTop <= 0 && !S.archiveShown) { S.archiveShown = true; renderConvs(); }
  else if (e.deltaY > 4 && S.archiveShown) { S.archiveShown = false; renderConvs(); }
}, {passive: true});
/* hold ⌘: numbers appear beside the first nine conversations; ⌘1–⌘9 opens them */
let cmdT;
addEventListener("keydown", e => {
  if (e.key === "Meta" && !e.repeat) { cmdT = setTimeout(() => document.body.classList.add("cmdhold"), 350); return; }
  if (e.metaKey && !e.altKey && !e.ctrlKey && !e.shiftKey && /^Digit[1-9]$/.test(e.code) && !S.modals.length) {
    const id = S.numbered[+e.code.slice(5) - 1];
    if (id) { e.preventDefault(); e.stopPropagation(); document.body.classList.remove("cmdhold"); openConv(id); }
  }
}, true);
const cmdOff = () => { clearTimeout(cmdT); document.body.classList.remove("cmdhold"); };
addEventListener("keyup", e => { if (e.key === "Meta") cmdOff(); }); addEventListener("blur", cmdOff);
addEventListener("keydown", e => { if (e.key !== "Meta" && document.body.classList.contains("cmdhold") && !/^Digit/.test(e.code)) cmdOff(); });

/* ---------- left pane tabs: Conversations · Voices · Contexts · Settings · Feedback ---------- */
S.ltab = "conv";
const LNEW = {conv: ["conv.new", "New conversation"], voices: ["voice.new", "New voice"], contexts: ["context.new", "New context"], feedback: ["feedback.new", "New report"]};
function leftTab(t) {
  S.ltab = t; S.trashOpen = false;
  document.querySelectorAll(".ltabs .ib").forEach(b => b.classList.toggle("on", b.dataset.t === t));
  if (S.prefs.layout && S.prefs.layout.noleft) togglePane("left");
  if (t === "settings") showSettings(S.settingsTab && S.settingsTab !== "feedback" ? S.settingsTab : "appearance");
  else if (t === "feedback") showSettings("feedback");
  else if (t === "conv" && (S.screen === "settings" || S.screen === "ctxview")) showChat();
  renderLeft();
}
function renderLeft() {
  const n = LNEW[S.ltab];
  $("lnew").innerHTML = n ? `<button class="ib newc" data-cmd="${n[0]}" data-tip="${n[1]}" aria-label="${n[1]}">${icon("plus")}<kbd data-key="${n[0]}"></kbd></button>` : "";
  paintKeys($("lnew"));
  if (S.ltab === "conv") return renderConvs();
  const row = (on, click, title, sub, menu) => `<div class="row-i conv ${on ? "on" : ""}" role="button" tabindex="0" onclick="${click}" ${menu ? `oncontextmenu="${menu}"` : ""}><span class="t" dir="auto">${esc(title)}</span>${sub ? `<span class="n">${esc(sub)}</span>` : ""}${menu ? `<button class="ib more" aria-label="More" onclick="event.stopPropagation();${menu}">${icon("more", 15)}</button>` : ""}</div>`;
  let html = "";
  if (S.ltab === "voices") html = S.voices.map(v => row(S.screen === "voice" && S.voiceEdit && S.voiceEdit.id === v.id, `openVoice('${v.id}')`, v.name, `${v.n_works}`, `voiceMenu(event,'${v.id}')`)).join("") || `<div class="empty-s">No voices yet. A voice answers in an author's manner, from their works.</div>`;
  else if (S.ltab === "contexts") html = S.wss.map(w => row(S.screen === "ctxview" && S.cxView === w.id, `openCtxView('${w.id}')`, w.title, `${w.n_items}`, `ctxMenu(event,'${w.id}')`)).join("") || `<div class="empty-s">No contexts yet. A context is a named set of sources with its own memory.</div>`;
  else if (S.ltab === "settings") html = [["appearance", "Appearance"], ["hotkeys", "Hotkeys"], ["snapshot", "Snapshot"], ["index", "Index"], ["activity", "Activity"]].map(([k, l]) => row(S.screen === "settings" && S.settingsTab === k, `showSettings('${k}');renderLeft()`, l)).join("");
  else if (S.ltab === "feedback") { html = `<div class="empty-s">Loading…</div>`; api("/api/feedback", {quiet: true}).then(l => { if (S.ltab === "feedback") $("convs").innerHTML = l.map(f => row(false, "showSettings('feedback')", (f.text || "").split("\n")[0] || "Report", f.heading.split(" ")[0])).join("") || `<div class="empty-s">No reports yet.</div>`; }).catch(() => {}); }
  $("convs").innerHTML = html;
}
function voiceMenu(e, id) {
  showMenu(e, [["Use in this conversation", "voice", () => setVoice(id)], ["Edit", "edit", () => openVoice(id)], ["Delete…", "trash", () => deleteVoiceById(id)]]);
}
function ctxMenu(e, wid) {
  const on = S.ctx.some(a => a.type === "context" && a.id === wid);
  showMenu(e, [[on ? "Remove from this conversation" : "Add to this conversation", "layers", () => on ? removeCtx({type: "context", id: wid}) : addCtx({type: "context", id: wid})],
    ["Edit its sources", "books", () => openPalette(sourcesProvider("", wid))], ["Rename…", "edit", () => renameCtx(wid)], ["Delete…", "trash", () => deleteCtx(wid)]]);
}
async function deleteCtx(wid) {
  const w = S.wss.find(x => x.id === wid); if (!w || !confirm(`Delete the context “${w.title}”? Its memory goes with it; conversations that used it keep their messages.`)) return;
  try { await api(`/api/workspaces/${wid}`, {method: "DELETE", quiet: true}); await loadContexts();
    if (S.ctx.some(a => a.type === "context" && a.id === wid)) await setCtx(S.ctx.filter(a => !(a.type === "context" && a.id === wid)));
    if (S.screen === "ctxview" && S.cxView === wid) showChat();
    renderLeft(); ok(`Context “${w.title}” deleted.`, true); } catch (e) { errN(e.message); }
}
/* a context, in the main area */
async function openCtxView(wid) {
  S.cxView = wid; showView("ctxView"); renderLeft();
  const w = S.wss.find(x => x.id === wid); if (!w) return;
  $("cxTitle").textContent = w.title;
  $("cxBody").innerHTML = `<p class="muted">Reading…</p>`;
  const d = await ctxItems(wid, true);
  const convs = S.convs.filter(c => !c.deleted && (c.context || []).some(a => a.type === "context" && a.id === wid));
  let mems = []; try { mems = await api(`/api/workspaces/${wid}/memory`, {quiet: true}); } catch (e) {}
  const on = S.ctx.some(a => a.type === "context" && a.id === wid);
  // In the Mac app the context's actions live on its row in the sidebar (edit, rename, delete), so the page shows none.
  const embedded = document.body.classList.contains("embed");
  $("cxBody").innerHTML = (embedded ? "" : `<div style="display:flex;gap:8px;flex-wrap:wrap;margin:6px 0 14px">
      <button class="btn primary" onclick="${on ? `removeCtx({type:'context',id:'${wid}'})` : `addCtx({type:'context',id:'${wid}'})`};openCtxView('${wid}')">${icon("layers", 14)}${on ? "Remove from this conversation" : "Add to this conversation"}</button>
      <button class="btn" onclick="openPalette(sourcesProvider('', '${wid}'))">${icon("books", 14)}Edit sources<kbd data-key="sources.open"></kbd></button>
      <button class="btn" onclick="renameCtx('${wid}')">${icon("edit", 14)}Rename</button><span style="flex:1"></span>
      <button class="btn danger" onclick="deleteCtx('${wid}')">${icon("trash", 14)}Delete</button></div>`) + `
    <h2>Zotero tags</h2><div class="chips">${(d && d.rule.tags || []).map(t => `<span class="chip">${icon("tag", 13)}${esc(t)}</span>`).join("") || `<span class="muted">None: its sources were picked one by one.</span>`}</div>
    <h2>Sources (${d ? d.items.length : 0})</h2><div class="cxlist">${d ? d.items.map(it => srcRow(it, wid, true)).join("") : ""}</div>
    <h2>Conversations (${convs.length})</h2>${convs.map(c => `<div class="row-i conv" role="button" tabindex="0" onclick="leftTab('conv');openConv('${c.id}')"><span class="t">${esc(c.title)}</span><span class="n">${esc(fmtTime(convTime(c)))}</span></div>`).join("") || `<p class="muted">None yet.</p>`}
    <h2>Memory (${mems.filter(m => m.state !== "archived").length})</h2>${mems.filter(m => m.state !== "archived").map(m => `<div class="mem"><div class="tx" dir="auto">${esc(m.text)}</div></div>`).join("") || `<p class="muted">Nothing yet.</p>`}`;
  paintKeys($("cxBody"));
}
function topbar() {
  const c = cur();
  $("wsTitle").textContent = c ? c.title : "New conversation";
  $("wsMeta").textContent = (c && c.archived ? "Archived · " : "") + ctxSummary(S.ctx);
}
/* recent conversations this session: ⌃Tab (hold ⌃, press Tab to move, release to open) */
S.mru = [];
function remember(id) { const c = S.convs.find(c => c.id === id); S.mru = [{id, title: c ? c.title : "Conversation"}, ...S.mru.filter(m => m.id !== id)].slice(0, 12); }
let SW = null;
function switcherNext() {
  if (S.mru.length < 2 && !SW) return notice("No other conversation opened in this session yet.", {force: true});
  if (!SW) { SW = {idx: 0}; openModal("switchOv", () => { SW = null; }); }
  SW.idx = (SW.idx + 1) % S.mru.length;
  $("switcher").innerHTML = `<div class="list">` + S.mru.map((m, i) => { const c = S.convs.find(x => x.id === m.id); return `<div class="it ${i === SW.idx ? "on" : ""}" data-i="${i}">${icon("chat", 18)}<div class="tx"><div class="t" dir="auto">${esc(c ? c.title : m.title)}</div><div class="s">${esc(c ? ctxSummary(c.context) : "")}</div></div></div>`; }).join("") +
    `</div><div class="foot">Hold ⌃ and press Tab to move · release ⌃ to open · Esc cancels</div>`;
  $("switcher").querySelectorAll(".it").forEach(el => el.onclick = () => { SW.idx = +el.dataset.i; switcherOpen(); });
}
function switcherOpen() { if (!SW) return; const m = S.mru[SW.idx]; closeModal(); if (m && m.id !== S.conv) openConv(m.id); }
addEventListener("keyup", e => { if (SW && (e.key === "Control" || e.key === "Meta" || e.key === "Alt")) switcherOpen(); });
async function openConv(id) {
  if (S.busy) clog("view.switch-while-busy", {from: S.conv, to: id}, "warn");
  S.conv = id; remember(id); $("log").innerHTML = ""; lastTs = 0;
  clog("view.conversation", {id});
  const c = cur();
  S.ctx = c ? [...(c.context || [])] : [{type: "library"}];
  setControls({...STANDARD, ...((c && c.controls) || {})});
  renderConvs(); topbar(); showChat(); renderContextTab(); loadMemory();
  let msgs; try { msgs = await api(`/api/conversations/${id}/messages`); } catch (e) { return errN(e.message); }
  for (const m of msgs) {
    if (S.conv !== id) return;
    if (m.role === "user") addRow("user", `<p dir="auto">${esc(m.content).replace(/\n/g, "<br>")}</p>`, m.created);
    else addAnswer(m.content, m.run, m.created, m.id);
  }
  if (S.insp === "sources") renderSourcesTab();
  $("q").focus();
}
function newConv() {
  S.conv = null; lastTs = 0; S.ctx = [{type: "library"}]; S.memory = [];
  setControls({...STANDARD});
  $("log").innerHTML = `<div class="empty">${icon("chat", 30)}New conversation<div style="font-size:12px;margin-top:6px"><kbd data-key="context.add"></kbd> add to the environment · <kbd data-key="sources.open"></kbd> sources · <kbd data-key="conv.search"></kbd> conversations · <kbd data-key="palette.open"></kbd> commands</div></div>`;
  paintKeys($("log"));
  renderConvs(); topbar(); renderContextTab(); showChat(); $("q").focus();
  if (S.insp === "sources") renderSourcesTab();
}
async function patchConv(id, fields) {
  await api(`/api/conversations/${id}`, {method: "PATCH", body: JSON.stringify(fields), quiet: true});
  const c = S.convs.find(c => c.id === id); if (c) Object.assign(c, fields);
  renderConvs(); topbar();
  return c;
}
async function pinConv(id, pinned) {
  try { const c = await patchConv(id, {pinned}); ok(`${pinned ? "Pinned" : "Unpinned"} “${c ? c.title : "conversation"}”.`); } catch (e) { errN(e.message); }
}
async function archiveConv(id, archived) {
  try { const c = await patchConv(id, {archived, ...(archived ? {pinned: false} : {})});
    ok(archived ? `Archived “${c ? c.title : "conversation"}”. Scroll up at the top of the list to see the archive.` : `“${c ? c.title : "Conversation"}” is back in your conversations.`, true); }
  catch (e) { errN(e.message); }
}
async function renameConv(id) {
  const c = S.convs.find(c => c.id === id);
  const t = prompt("Conversation name", c ? c.title : ""); if (!t) return;
  try { await patchConv(id, {title: t}); ok(`Renamed to “${t}”.`); } catch (e) { errN(e.message); }
}
/* context menu, keyboard-navigable */
function showMenu(e, items) {
  e.preventDefault(); e.stopPropagation();
  const m = $("menu");
  m.innerHTML = items.map((it, i) => it === "-" ? `<div class="msep"></div>` : typeof it === "string" ? `<div class="ms">${esc(it)}</div>`
    : `<div class="mi" role="menuitem" tabindex="-1" data-i="${i}">${icon(it[1])}${esc(it[0])}${it[3] ? `<span class="ck">${icon("check", 14)}</span>` : ""}</div>`).join("");
  m.onclick = ev => { const d = ev.target.closest(".mi"); if (d) { const keep = items[+d.dataset.i][4]; if (!keep) closeMenu(); items[+d.dataset.i][2](); } };
  m.style.display = "block";
  const anchor = e.currentTarget && e.currentTarget.getBoundingClientRect && e.type === "click" ? e.currentTarget.getBoundingClientRect() : null;
  const x = anchor ? anchor.left : e.clientX;
  let y = anchor ? anchor.bottom + 4 : e.clientY;
  if (anchor && y + m.offsetHeight > innerHeight - 6) y = anchor.top - m.offsetHeight - 4;
  m.style.left = Math.max(6, Math.min(x, innerWidth - m.offsetWidth - 6)) + "px"; m.style.top = Math.max(6, Math.min(y, innerHeight - m.offsetHeight - 6)) + "px";
  S.menuIdx = -1;
  m.onkeydown = ev => {
    const its = [...m.querySelectorAll(".mi")];
    if (ev.key === "ArrowDown" || ev.key === "ArrowUp") { ev.preventDefault(); S.menuIdx = (S.menuIdx + (ev.key === "ArrowDown" ? 1 : its.length - 1)) % its.length; its.forEach((x, i) => x.classList.toggle("on", i === S.menuIdx)); its[S.menuIdx].focus(); }
    else if (ev.key === "Enter" && S.menuIdx >= 0) { ev.preventDefault(); its[S.menuIdx].click(); }
    else if (ev.key === "Escape") { ev.preventDefault(); closeMenu(); }
  };
  m.tabIndex = -1; m.focus();
}
function closeMenu() { $("menu").style.display = "none"; document.querySelectorAll(".menu-open").forEach(x => x.classList.remove("menu-open")); }
document.addEventListener("click", e => { if (!e.target.closest("#menu")) closeMenu(); });
function convMenu(e, id) {
  const c = S.convs.find(c => c.id === id) || {};
  const row = e.target.closest && e.target.closest(".row-i.conv"); if (row) setTimeout(() => row.classList.add("menu-open"), 0);
  showMenu(e, [[c.pinned ? "Unpin" : "Pin", "pin", () => pinConv(id, !c.pinned)], ["Rename…", "edit", () => renameConv(id)],
    [c.archived ? "Unarchive" : "Archive", "archive", () => archiveConv(id, !c.archived)]]
    .concat(id !== S.conv ? [["Add to this conversation", "layers", () => addCtx({type: "conversation", id})]] : [])
    .concat(["-", ["Delete", "trash", () => trashConv(id)]]));
}
document.addEventListener("keydown", e => {
  if ((e.key === "Enter" || e.key === " ") && e.target.matches && e.target.matches(".row-i[role=button]")) { e.preventDefault(); e.target.click(); }
});

/* =====================================================================
   conversation settings (right pane, first tab) and voice (context tab)
   ===================================================================== */
/* conversation settings live under the question box: Depth · Length · Language · Voice */
const CHOICES = {
  depth: [["fast", "Fast"], ["standard", "Standard"], ["deep", "Deep"]],
  length: [["sentence", "Sentence"], ["paragraph", "Paragraph"], ["multi", "Several paragraphs"]],
  language: [["simple", "Simple"], ["standard", "Standard"], ["technical", "Technical"]],
};
S.ctl = {...STANDARD};
const labelOf = (k, v) => (CHOICES[k].find(c => c[0] === v) || [v, v])[1];
function controlsNow() { return {...S.ctl}; }
function renderCset() {
  const c = S.ctl, el = $("cset"); if (!el) return;
  el.innerHTML = `${c.voice ? `${icon("voice", 13)}<span>${esc(voiceName(c.voice))}</span><span class="sep">·</span>` : ""}<span>${labelOf("depth", c.depth)}</span><span class="sep">·</span><span>${labelOf("length", c.length)}</span><span class="sep">·</span><span>${labelOf("language", c.language)}</span>${icon("chev", 12)}`;
}
function setControls(c, flash = []) {
  S.ctl = {...S.ctl, ...c};
  if (S.ctl.voice && !S.voices.some(v => v.id === S.ctl.voice)) S.ctl.voice = "";
  renderCset();
  if (flash.length) { $("cset").classList.add("flash"); setTimeout(() => $("cset").classList.remove("flash"), 1800); }
}
async function persistControls() {
  if (!S.conv) return;
  try { await patchConv(S.conv, {controls: controlsNow()}); } catch (e) { errN(e.message); }
}
function setCtl(k, v) { S.ctl[k] = v; renderCset(); clog("controls.change", {[k]: v}); persistControls(); }
function stepControl(k, d) {
  const L = CHOICES[k].map(c => c[0]), i = L.indexOf(S.ctl[k]), j = Math.max(0, Math.min(L.length - 1, i + d));
  if (j !== i) { setCtl(k, L[j]); ok(`${k[0].toUpperCase() + k.slice(1)}: ${labelOf(k, L[j])}.`); }
}
function csetMenu(e) {
  const c = S.ctl, ic = {depth: "layers", length: "lines", language: "text"};
  const g = (k, t) => [t, ...CHOICES[k].map(([v, l]) => [l, ic[k], () => setCtl(k, v), c[k] === v])];
  showMenu(e, [...g("depth", "Depth"), "-", ...g("length", "Length"), "-", ...g("language", "Language"), "-", "Voice",
    ["Neutral", "chat", () => setVoice(""), !c.voice], ...S.voices.map(v => [v.name, "voice", () => setVoice(v.id), c.voice === v.id]), ["New voice…", "plus", () => openVoiceSheet()]]);
}
function setVoice(id) { setCtl("voice", id); ok(`Voice: ${voiceName(id)}.`); }
function plusMenu(e) {
  showMenu(e, [["Attach a file…", "doc", () => $("fileIn").click()], ["Add to the environment…", "layers", () => openPalette(ctxProvider())],
    ["Collections…", "tag", () => openPalette(collectionsProvider())], ["Sources…", "books", () => openPalette(sourcesProvider())], "-",
    ["New persistent instruction…", "sparkle", () => openPromptSheet()], ["Import skill…", "import", () => $("skillIn").click()]]);
}
/* dictation (Safari and Chrome); the chevron picks its language */
let REC = null;
const DICT = [["en-US", "English"], ["fa-IR", "فارسی (Persian)"], ["fr-FR", "Français"]];
function dictate() {
  const SR = window.SpeechRecognition || window.webkitSpeechRecognition;
  if (!SR) return warnN("This browser can't take dictation. Use macOS Dictation instead: press the Dictation key, or fn twice, in the question box.");
  if (REC) { REC.stop(); return; }
  REC = new SR(); REC.lang = S.prefs.dictlang || "en-US"; REC.interimResults = true; REC.continuous = true;
  const base = $("q").value.trim() ? $("q").value.replace(/\s*$/, " ") : "";
  REC.onresult = e => { let t = ""; for (const r of e.results) t += r[0].transcript; $("q").value = base + t; autosize(); };
  REC.onend = () => { REC = null; $("mic").classList.remove("on"); $("q").focus(); };
  REC.onerror = e => { if (e.error !== "aborted" && e.error !== "no-speech") errN("Dictation stopped: " + e.error); };
  REC.start(); $("mic").classList.add("on"); $("q").focus();
}
function dictMenu(e) {
  const L = S.prefs.dictlang || "en-US";
  showMenu(e, ["Dictation language", ...DICT.map(([code, name]) => [name, "text", () => { S.prefs.dictlang = code; api("/api/ui", {method: "POST", body: JSON.stringify({key: "dictlang", value: code}), quiet: true}).catch(() => {}); ok(`Dictation: ${name}.`); }, L === code])]);
}
/* Claude plan usage, bottom right */
async function loadUsage(force) {
  try { renderUsage(await api("/api/usage" + (force ? "?force=1" : ""), {quiet: true})); } catch (e) { renderUsage({error: e.message}); }
}
function fmtReset(iso) {
  const t = new Date(iso), h = (t - Date.now()) / 3600000;
  if (isNaN(h)) return "";
  return h < 24 ? `in ${h < 1 ? Math.max(1, Math.round(h * 60)) + " min" : Math.round(h) + " h"}` : t.toLocaleDateString(undefined, {weekday: "short", hour: "numeric", minute: "2-digit"});
}
function renderUsage(u) {
  const box = $("usage"); if (!box) return;
  if (!u || u.error || !u.session) { box.innerHTML = `<span class="ub" data-tip="${esc((u && u.error) || "No usage reported.")}"><span class="ul">Claude usage unavailable</span></span>`; return; }
  const bar = (label, x) => {
    const left = Math.max(0, Math.min(100, 100 - x.used));
    return `<span class="ub" data-tip="${label}: ${x.used}% used${x.resets_at ? " · resets " + fmtReset(x.resets_at) : ""} · click to refresh"><span class="ul">${label}</span><span class="bar"><i class="${left < 15 ? "low" : left < 35 ? "mid" : ""}" style="width:${left}%"></i></span><span class="up">${Math.round(left)}% left</span></span>`;
  };
  box.innerHTML = bar("Session", u.session) + (u.week ? bar("Week", u.week) : "");
}

/* =====================================================================
   asking
   ===================================================================== */
async function send() {
  const q = $("q").value.trim();
  if (S.busy || !q) return;
  if (!TOKEN) return errN("This page was opened without its key. Use the address printed in Terminal (it ends in ?t=…).");
  S.busy = true; updateSend();
  const sentFrom = S.conv;
  if (!S.conv) $("log").innerHTML = "";
  addRow("user", `<p dir="auto">${esc(q).replace(/\n/g, "<br>")}</p>`, Date.now() / 1000);
  $("q").value = ""; autosize();
  const row = addRow("assistant", `<span class="typing"><i></i><i></i><i></i></span>`);
  voiceLabel(row, S.ctl.voice);
  const meta = row.querySelector(".meta"), rid = "m" + Math.random().toString(36).slice(2, 8);
  row.dataset.rid = rid;
  const controls = controlsNow(), t0 = performance.now();
  clog("ask.send", {conversation: sentFrom, controls, context: S.ctx.map(a => a.type), chars: q.length});
  try {
    const r = await fetch("/api/ask", {method: "POST", headers: {"Content-Type": "application/json", "X-RC-Token": TOKEN || ""},
      body: JSON.stringify({question: q, conversation_id: S.conv, context: S.ctx, ...controls})});
    if (!r.ok) { let d = await r.text(); try { d = JSON.parse(d).detail; } catch (e) {} throw new Error(d); }
    const reader = r.body.getReader(), dec = new TextDecoder(); let buf = "";
    while (true) {
      const {value, done} = await reader.read(); if (done) break;
      buf += dec.decode(value, {stream: true});
      let i;
      while ((i = buf.indexOf("\n\n")) >= 0) {
        const line = buf.slice(0, i); buf = buf.slice(i + 2);
        if (!line.startsWith("data: ")) continue;
        const ev = JSON.parse(line.slice(6));
        clog("sse", {type: ev.type, at: Math.round(performance.now() - t0), visible: row.isConnected});
        if (ev.type === "conversation") { if (S.conv !== ev.id && S.conv === sentFrom) { S.conv = ev.id; loadConvs().then(() => remember(ev.id)); } }
        else if (ev.type === "controls") {
          if ((ev.changed || []).length) { setControls(ev.controls, ev.changed); voiceLabel(row, ev.controls.voice); notice(`Voice → ${voiceName(ev.controls.voice)} for this conversation`, {important: true}); }
          const once = ev.once || [], ans = ev.answer || ev.controls;
          if (once.length) notice("This answer: " + once.map(k => `${k[0].toUpperCase() + k.slice(1)} → ${labelOf(k, ans[k])}`).join(", "), {important: true});
        }
        else if (ev.type === "tool") meta.textContent = stepText(ev);
        else if (ev.type === "status") { meta.textContent = ev.text; notice(ev.text, {level: "warn"}); }
        else if (ev.type === "error") { meta.innerHTML = `<span class="err">${esc(ev.text)}</span>`; errN("The answer failed: " + ev.text); }
        else if (ev.type === "done") {
          S.runs[rid] = ev.run; meta.textContent = "";
          row.dataset.mid = ev.message_id || "";
          if (ev.memory) { S.memory = [...ev.memory, ...S.memory]; renderMemory(); }
          if (ev.answer) await typeOut(row, ev.answer, rid);
          else row.querySelector(".bubble").innerHTML = `<p class="muted">(no answer)</p>`;
          meta.innerHTML = metaHtml(ev.run, rid);
          renderChips(row);
          S.busy = false; updateSend(); loadConvs(); setTimeout(() => loadUsage(true), 1500);
          if (S.insp === "sources") renderSourcesTab();
        }
        else if (ev.type === "title") { const c = S.convs.find(c => c.id === ev.id); if (c) { c.title = ev.text; renderConvs(); topbar(); } activity(`Conversation topic: “${ev.text}”`); }
        if (ev.type !== "done") scrollDown();
      }
    }
  } catch (e) {
    clog("ask.error", {msg: e.message}, "error");
    errN("The question couldn't be answered: " + e.message);
    row.querySelector(".bubble").innerHTML = `<p class="muted">No answer.</p>`;
    meta.innerHTML = `<span class="err">${esc(e.message)}</span>`;
  }
  S.busy = false; updateSend(); loadConvs(); status();
}
function stepText(ev) {
  const what = {search: "Searching", exact: "Looking for the exact words", find: "Finding pages in", read: "Reading", metadata: "Checking the record of", scope: "Listing the sources", memory: "Noting for memory", notes: "Searching your notes for", conversation: "Reading an earlier conversation", file: "Reading an attached file"}[ev.kind] || ev.kind;
  const arg = ev.query || ev.term ? `“${ev.query || ev.term}”` : ev.key ? ev.key + (ev.pages ? ", pp. " + ev.pages : "") : "";
  return `${what} ${arg}…`;
}
function autosize() { const t = $("q"); t.style.height = "auto"; t.style.height = Math.min(t.scrollHeight, 180) + "px"; updateSend(); }
function updateSend() { $("send").disabled = S.busy || !$("q").value.trim(); }
$("q").addEventListener("input", autosize);
$("q").addEventListener("keydown", e => { if (e.key === "Enter" && !e.shiftKey && !e.isComposing && e.keyCode !== 229) { e.preventDefault(); send(); } });

/* =====================================================================
   right pane: Conversation settings · Context · Sources
   ===================================================================== */
function inspTab(t) {
  if (t === "context" || t === "conv") t = "env";
  S.insp = t;
  if (S.prefs.layout && S.prefs.layout.noright) togglePane("right");
  ["env", "sources"].forEach(x => { $("tab-" + x).classList.toggle("on", x === t); $("r" + x).style.display = x === t ? "" : "none"; });
  if (t === "env") renderEnvTab();
  if (t === "sources") renderSourcesTab();
}
function grp(key, ico, title, body, acts = "") {
  const closed = S.prefs.layout && S.prefs.layout.closed[key];
  return `<div class="grp ${closed ? "closed" : ""}" data-grp="${key}"><div class="gh" onclick="foldGrp(event,'${key}')">${icon("chev").replace('class="ico"', 'class="ico chev"')}${icon(ico)}<span>${title}</span><span class="acts">${acts}</span></div><div class="gb">${body}</div></div>`;
}
function foldGrp(e, key) { if (e.target.closest("button,select,input,a")) return; const L = S.prefs.layout; L.closed[key] = !L.closed[key]; e.currentTarget.parentElement.classList.toggle("closed", L.closed[key]); saveLayout(); }
function attRow(a) {
  const i = S.ctx.indexOf(a), L = ctxLabel(a), b = (tip, ic, fn) => `<button class="ib" data-tip="${tip}" onclick="${fn}">${icon(ic, 15)}</button>`;
  const extra = a.type === "prompt" ? b("Edit", "edit", `openPromptSheet('${a.id}')`)
    : a.type === "note" ? `<a class="ib" data-tip="Open in Obsidian" href="${noteUrl(a.path)}">${icon("external", 15)}</a>`
    : a.type === "conversation" ? b("Open it", "chat", `openConv('${a.id}')`) : "";
  return `<div class="src">${icon(L.icon)}<div class="bd"><div dir="auto">${esc(L.title)}</div><div class="k" dir="auto">${esc(L.sub)}</div></div><div class="acts">${extra}${b("Remove", "x", `removeCtxAt(${i})`)}</div></div>`;
}
/* Environment: Scope · Persistent instructions · Attachments · Other conversations · Memory */
function renderEnvTab() {
  const box = $("renvBody"); if (!box) return;
  const has = t => S.ctx.some(a => a.type === t);
  const sw = t => { const L = KIND[t]; return `<label class="scope-row">${icon(L.icon)}<span class="bd"><span>${L.title}</span><span class="k">${L.sub}</span></span><input type="checkbox" class="sw" ${has(t) ? "checked" : ""} onchange="toggleScope('${t}', this.checked)"></label>`; };
  const list = types => S.ctx.filter(a => types.includes(a.type)).map(attRow).join("") || `<div class="none-s">None</div>`;
  const add = (sect, tip) => `<button class="ib" data-tip="${tip}" onclick="openPalette(ctxProvider('${sect}'))">${icon("plus", 14)}</button>`;
  const nOf = types => S.ctx.filter(a => types.includes(a.type)).length;
  const cnt = n => n ? ` <span class="cnt">${n}</span>` : "";
  box.innerHTML = grp("scope", "globe", "Scope", sw("library") + sw("web") + sw("vault"))
    + grp("instructions", "sparkle", "Persistent instructions" + cnt(nOf(["prompt"])), list(["prompt"]), add("instructions", "Add a persistent instruction"))
    + grp("attachments", "doc", "Attachments" + cnt(nOf(["file", "note"])), list(["file", "note"]), add("attachments", "Attach a file or an Obsidian note"))
    + grp("others", "chat", "Other conversations" + cnt(nOf(["conversation"])), list(["conversation"]), add("others", "Add another conversation"))
    + grp("memory", "bookmark", "Memory" + cnt(S.memory.filter(m => m.state !== "archived").length), memoryBody());
  paintKeys(box);
}
const renderContextTab = renderEnvTab;
async function toggleScope(t, on) { on ? await addCtx({type: t}) : await removeCtx({type: t}); }
function citedInConversation() {
  const map = new Map(), notes = new Map();
  document.querySelectorAll("#log .row.them").forEach(r => {
    const run = S.runs[r.dataset.rid]; if (!run) return;
    for (const s of run.sources || []) {
      const e = map.get(s.key) || {...s, pages: []};
      e.pages = [...new Set([...e.pages, ...(s.pages || [])])];
      map.set(s.key, e);
    }
    for (const n of run.notes || []) notes.set(n.path, n);
  });
  return {sources: [...map.values()], notes: [...notes.values()]};
}
/* one line per source; actions on hover */
function srcRow(s, wid, inside) {
  const b = (tip, ic, fn) => `<button class="ib" data-tip="${tip}" onclick="${fn}">${icon(ic, 15)}</button>`;
  return `<div class="src one" id="src-${s.key}" dir="auto" data-tip="${esc(s.key)}${s.pages && s.pages.length ? " · p. " + esc(s.pages.join(", ")) : ""}"><div class="bd">${esc(s.authors || "—")} (${esc(s.year || "n.d.")}) <i>${esc(s.title)}</i></div>
    <div class="acts">${b("Open the PDF", "pdf", `openPdf('${s.key}')`)}${b("Show in Zotero", "reveal", `location.href='zotero://select/library/items/${s.key}'`)}
      ${wid ? b(inside ? "Remove from the context" : "Add to the context", inside ? "minus" : "plus", `wsSources(${inside ? `{remove:['${s.key}']}` : `{add:['${s.key}']}`}, '${wid}')`) : ""}</div></div>`;
}
async function colItems(tag, force) {
  S.colItems = S.colItems || {};
  if (force || !S.colItems[tag]) { try { S.colItems[tag] = await api(`/api/collections/items?tag=${encodeURIComponent(tag)}`, {quiet: true}); } catch (e) { S.colItems[tag] = []; } }
  return S.colItems[tag];
}
/* Sources: Citations · Collections (attached collections and contexts, each with its sources) */
async function renderSourcesTab(focusKey) {
  const box = $("rsources"), cited = citedInConversation();
  const wids = S.ctx.filter(a => a.type === "context").map(a => a.id).filter(id => S.wss.some(w => w.id === id));
  const tags = S.ctx.filter(a => a.type === "collection").map(a => a.id);
  await Promise.all([...wids.map(id => ctxItems(id)), ...tags.map(t => colItems(t))]);
  const owner = new Map();
  wids.forEach(id => (S.items[id] ? S.items[id].items : []).forEach(it => { if (!owner.has(it.key)) owner.set(it.key, id); }));
  let html = grp("cited", "quote", "Citations" + (cited.sources.length ? ` <span class="cnt">${cited.sources.length}</span>` : ""),
    cited.sources.map(s => srcRow(s, owner.get(s.key) || wids[0], owner.has(s.key))).join("") +
    cited.notes.map(n => `<div class="src one"><div class="bd">${icon("note", 13)} ${esc(n.title)}</div><div class="acts"><a class="ib" data-tip="Open in Obsidian" href="${noteUrl(n.path)}">${icon("external", 15)}</a></div></div>`).join("")
    || `<div class="none-s">None yet</div>`);
  const sub = (key, ic, title, n, acts, body) => {
    const closed = S.prefs.layout.closed[key];
    return `<div class="subg ${closed ? "closed" : ""}"><div class="subh" onclick="foldGrp(event,'${key}')">${icon("chev", 12).replace('class="ico"', 'class="ico chev"')}${icon(ic, 14)}<span class="t" dir="auto">${esc(title)}</span><span class="cnt">${n}</span><span class="acts">${acts}</span></div><div class="gb">${body}</div></div>`;
  };
  const b = (tip, ic, fn) => `<button class="ib" data-tip="${tip}" onclick="${fn}">${icon(ic, 14)}</button>`;
  let cols = tags.map(t => sub("col-" + t, "tag", t, (S.colItems[t] || []).length, b("Remove from this conversation", "x", `removeCtx({type:'collection',id:'${t.replace(/'/g, "\\'")}'})`),
    (S.colItems[t] || []).map(it => srcRow(it, null, false)).join("") || `<div class="none-s">No items</div>`)).join("");
  cols += wids.map(id => { const w = S.wss.find(x => x.id === id), d = S.items[id];
    return sub("ctx-" + id, "folder", w.title, d ? d.items.length : 0, b("Add or remove sources", "books", `openPalette(sourcesProvider('', '${id}'))`) + b("Remove from this conversation", "x", `removeCtx({type:'context',id:'${id}'})`),
      d ? d.items.map(it => srcRow(it, id, true)).join("") || `<div class="none-s">No sources</div>` : ""); }).join("");
  html += grp("collections", "tag", "Collections" + (tags.length + wids.length ? ` <span class="cnt">${tags.length + wids.length}</span>` : ""),
    cols || `<div class="none-s">${S.ctx.some(a => a.type === "library") ? "None: Ibid. searches your whole library." : "None."}</div>`,
    `<button class="ib" data-tip="Add collections" onclick="openPalette(collectionsProvider())">${icon("plus", 14)}</button>`);
  box.innerHTML = html; paintKeys(box);
  if (focusKey) { const el = $("src-" + focusKey); if (el) { el.scrollIntoView({block: "center"}); el.classList.add("flash"); setTimeout(() => el.classList.remove("flash"), 1400); } }
}
function showSources(rid, key) { inspTab("sources"); renderSourcesTab(key); }
function noteUrl(path) {
  const v = (S.notesInfo && S.notesInfo.vault_name) || "";
  return `obsidian://open?vault=${encodeURIComponent(v)}&file=${encodeURIComponent(path.replace(/\.md$/, ""))}`;
}
function openNote(rid, title) {
  const run = S.runs[rid] || {}, n = (run.notes || []).find(n => n.title === title);
  if (n) location.href = noteUrl(n.path);
  else { const a = S.ctx.find(a => a.type === "note" && (a.title === title || (a.path || "").endsWith(title + ".md"))); if (a) location.href = noteUrl(a.path); else notice(`“${title}” isn't among the notes this answer used.`, {level: "warn"}); }
}
async function wsSources(change, wid = firstCtx()) {
  const w = S.wss.find(x => x.id === wid); if (!w) return;
  const before = (S.items[wid] && S.items[wid].rule.tags || []).length;
  try {
    const r = await api(`/api/workspaces/${wid}/sources`, {method: "PUT", body: JSON.stringify(change)});
    const what = change.tags ? (change.tags.length > before ? `Collection “${change.tags[change.tags.length - 1]}” added` : "Collection removed") : change.add ? (change.add.length > 1 ? `${change.add.length} sources added` : "Source added") : (change.remove.length > 1 ? `${change.remove.length} sources removed` : "Source removed");
    ok(`${what}. “${w.title}” now has ${r.n_items} sources.`);
    if (r.flagged) notice(`${r.flagged} memory entr${r.flagged === 1 ? "y cites" : "ies cite"} a removed source and ${r.flagged === 1 ? "is" : "are"} flagged for review.`, {level: "warn"});
    await loadContexts(); await ctxItems(wid, true);
    renderContextTab(); loadMemory();
    if (S.insp === "sources") renderSourcesTab();
  } catch (e) { errN(e.message); }
}

/* ---------- memory (inside the Context tab) ---------- */
async function loadMemory() {
  if (!S.conv) S.memory = [];
  else { try { S.memory = await api(`/api/conversations/${S.conv}/memory`, {quiet: true}); } catch (e) { S.memory = []; } }
  renderMemory(); renderAllChips();
}
function renderMemory() { if (S.insp === "env") renderEnvTab(); }
function memoryBody() {
  const f = S.memFilter;
  const want = m => f === "all" ? m.state !== "archived" : f === "review" ? m.state === "proposed" : f === "flagged" ? m.flagged : m.state === "archived";
  const list = S.memory.filter(want);
  const count = k => S.memory.filter(m => k === "review" ? m.state === "proposed" : m.flagged).length;
  const fb = (k, label) => `<button class="${f === k ? "on" : ""}" onclick="S.memFilter='${k}';renderMemory()">${label}</button>`;
  return `<div class="filters">${fb("all", "All")}${fb("review", `To review (${count("review")})`)}${count("flagged") ? fb("flagged", `Flagged (${count("flagged")})`) : ""}${fb("archived", "Archived")}</div>
    ${list.map(memHtml).join("") || `<p class="muted" style="font-size:12.5px">${S.memory.length ? "Nothing here." : "Ibid. proposes entries as you talk; you approve them. They belong to the first context attached, or to this conversation."}</p>`}`;
}
function memHtml(m) {
  const ev = (m.evidence || []).map(e => `<a href="zotero://select/library/items/${e.key}" style="color:var(--accent)">${e.key}${e.page ? " p. " + esc(e.page) : ""}</a>`).join(", ");
  const b = (tip, ic, fn) => `<button class="ib" data-tip="${tip}" onclick="${fn}">${icon(ic, 14)}</button>`;
  return `<div class="mem ${m.state}" id="mem-${m.id}">
    <div class="hd"><span class="badge">${esc(PROV[m.provenance])}</span>
      ${m.state === "proposed" ? `<span class="badge proposed">${NEEDS_APPROVAL.includes(m.provenance) ? "needs approval" : "unreviewed"}</span>` : m.state === "archived" ? `<span class="badge">archived</span>` : ""}
      ${m.flagged ? `<span class="badge flag" data-tip="${esc(m.flag_reason)}">flagged</span>` : ""}${m.pinned ? icon("pin", 13) : ""}
      <span class="acts">${m.state === "proposed" ? b("Approve", "check", `memSet('${m.id}',{state:'approved'})`) : ""}${b("Edit", "edit", `memEdit('${m.id}')`)}
        ${b(m.pinned ? "Unpin" : "Pin: always in the brief", "pin", `memSet('${m.id}',{pinned:${!m.pinned}})`)}${m.flagged ? b("Mark as reviewed", "check", `memSet('${m.id}',{flagged:false})`) : ""}
        ${b(m.state === "archived" ? "Restore" : "Archive", "archive", `memSet('${m.id}',{state:'${m.state === "archived" ? "approved" : "archived"}'})`)}${b("Delete", "trash", `memDelete('${m.id}')`)}</span></div>
    <div class="tx" dir="auto">${esc(m.text)}</div>
    <div class="muted" style="font-size:11px;margin-top:2px">${ev ? "Sources: " + ev + " · " : ""}${fmtTime(m.updated)}${m.flagged ? " · " + esc(m.flag_reason) : ""}</div></div>`;
}
async function memSet(id, fields) {
  try { const m = await api(`/api/memory/${id}`, {method: "PATCH", body: JSON.stringify(fields), quiet: true});
    S.memory = S.memory.map(x => x.id === id ? m : x); renderMemory(); renderAllChips();
    ok(fields.state === "approved" ? "Saved to memory." : fields.state === "archived" ? "Archived: no longer used in answers." : fields.pinned === true ? "Pinned: in every answer's brief." : fields.pinned === false ? "Unpinned." : fields.flagged === false ? "Marked as reviewed." : "Memory entry updated."); } catch (e) { errN(e.message); }
}
function memEdit(id) {
  const el = document.querySelector(`#mem-${id} .tx`); el.contentEditable = "true"; el.focus();
  const done = async save => { el.contentEditable = "false"; el.onkeydown = el.onblur = null; if (save) await memSet(id, {text: el.innerText}); else renderMemory(); };
  el.onkeydown = e => { if (e.key === "Enter" && !e.shiftKey) { e.preventDefault(); done(true); } if (e.key === "Escape") { e.stopPropagation(); done(false); } };
  el.onblur = () => done(true);
}
async function memDelete(id) {
  if (!confirm("Delete this memory entry? (Archive keeps it out of the brief without deleting it.)")) return;
  try { await api(`/api/memory/${id}`, {method: "DELETE", quiet: true}); S.memory = S.memory.filter(m => m.id !== id); renderMemory(); renderAllChips(); ok("Memory entry deleted."); } catch (e) { errN(e.message); }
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
async function zTags() { if (!S.tags) { try { S.tags = (await api("/api/tags")).tags; } catch (e) { S.tags = []; } } return S.tags; }

/* =====================================================================
   new workspace sheet
   ===================================================================== */
let wsAC;
function openWsSheet() {
  S.chips = []; S.picked = []; $("wtitle").value = ""; renderPicked();
  wsAC = makeAC($("wsTagsAC"), {placeholder: "Collections (Zotero tags): type to search; * for wildcards", chips: () => S.chips,
    add: v => { if (!S.chips.includes(v)) S.chips.push(v); previewWs(); }, remove: i => { S.chips.splice(i, 1); previewWs(); },
    fetch: async q => { q = q.replace(/^#/, "").toLowerCase(); const tags = await zTags();
      if (/[*?]/.test(q)) { const rx = new RegExp("^" + q.replace(/[.+^${}()|[\]\\]/g, "\\$&").replace(/\*/g, ".*").replace(/\?/g, ".") + "$", "i"); const n = tags.filter(t => rx.test(t.tag)).length; return [{value: q, label: q, sub: `${n} matching collection${n === 1 ? "" : "s"}`}]; }
      return tags.filter(t => t.tag.toLowerCase().includes(q) && !S.chips.includes(t.tag)).sort((a, b) => (a.tag.toLowerCase().startsWith(q) ? 0 : 1) - (b.tag.toLowerCase().startsWith(q) ? 0 : 1) || a.tag.localeCompare(b.tag)).slice(0, 30).map(t => ({value: t.tag, label: t.tag, sub: t.numItems ?? ""})); },
    free: v => { v = v.replace(/^#/, ""); if (/[*?]/.test(v) || (S.tags || []).some(t => t.tag.toLowerCase() === v.toLowerCase())) return v; notice(`No collection “${v}”. Pick one from the list, or use * as a wildcard.`, {level: "warn"}); return null; },
    enter: () => createWs()});
  openModal("wsSheet", () => { S.pickFor = null; });
  zTags();
}
function renderPicked() {
  $("pickedN").textContent = S.picked.length ? `${S.picked.length} item${S.picked.length === 1 ? "" : "s"} picked` : "";
  $("wsCreate").disabled = !(S.chips.length || S.picked.length);
}
function pickForSheet() { S.pickFor = "sheet"; openPalette({...sourcesProvider(), onClose: () => { S.pickFor = "sheet"; }}); }
let prevT;
function previewWs() {
  renderPicked(); clearTimeout(prevT);
  if (!S.chips.length && !S.picked.length) { $("wprev").textContent = "Add tags or items to see what the context holds."; return; }
  $("wprev").textContent = "Counting items…";
  prevT = setTimeout(async () => {
    try {
      const p = await api("/api/tags/preview", {method: "POST", body: JSON.stringify({title: "x", tags: S.chips, items: S.picked.map(x => x.key)})});
      $("wprev").innerHTML = `<b style="color:var(--text)">${p.n_items} item${p.n_items === 1 ? "" : "s"} in total</b>${p.unmatched_tags.length ? `<br><span class="err">No items: ${esc(p.unmatched_tags.join(", "))}</span>` : ""}` +
        p.sample.slice(0, 10).map(s => `<div dir="auto">${esc(s.authors)} (${esc(s.year)}) ${esc(s.title).slice(0, 70)}</div>`).join("") + (p.n_items > 10 ? "<div>…</div>" : "");
    } catch (e) { $("wprev").innerHTML = `<span class="err">${esc(e.message)}</span>`; }
  }, 300);
}
$("wtitle").addEventListener("keydown", e => { if (e.key === "Enter") { e.preventDefault(); wsAC && wsAC.input.focus(); } });
async function createWs() {
  if (!$("wtitle").value.trim()) { $("wtitle").focus(); return notice("Give the context a name.", {level: "warn"}); }
  if (!S.chips.length && !S.picked.length) return notice("Add at least one tag or item.", {level: "warn"});
  try {
    const name = $("wtitle").value.trim();
    const r = await api("/api/workspaces", {method: "POST", body: JSON.stringify({title: name, tags: S.chips, items: S.picked.map(x => x.key)})});
    S.pickFor = null; closeModal(); await loadContexts(); await addCtx({type: "context", id: r.id}, true);
    ok(`Context “${name}” made with ${r.n_items} sources and added to this conversation.`, true);
    if (r.unmatched_tags && r.unmatched_tags.length) notice(`No items carry: ${r.unmatched_tags.join(", ")}.`, {level: "warn"});
  } catch (e) { $("wprev").innerHTML = `<span class="err">${esc(e.message)}</span>`; }
}

/* =====================================================================
   voices
   ===================================================================== */
const voiceName = id => { const v = S.voices.find(v => v.id === id); return v ? v.name : "Neutral"; };
function voiceLabel(row, id, info) {
  const v = info || S.voices.find(v => v.id === id);
  row.classList.toggle("voiced", !!(id && v));
  const old = row.querySelector(".vlabel"); if (old) old.remove();
  if (id && v) row.insertAdjacentHTML("afterbegin", `<div class="vlabel">${icon("voice", 12)}${esc(v.name)} · voice, from ${v.works ?? v.n_works ?? "?"} works</div>`);
}
async function loadVoices() {
  try { S.voices = await api("/api/voices", {quiet: true}); } catch (e) { S.voices = []; }
  if (S.ctl.voice && !S.voices.some(v => v.id === S.ctl.voice)) S.ctl.voice = "";
  renderCset(); renderLeft();
}
/* new voice: authors autocomplete from the library; works with checkboxes to leave some out */
let NV = {authors: [], exclude: new Set(), works: []};
const creatorFetch = async q => { try { return (await api(`/api/creators?q=${encodeURIComponent(q)}`)).map(c => ({value: c.name, label: c.name, sub: `${c.count} item${c.count === 1 ? "" : "s"}${c.roles.includes("author") ? "" : " · " + c.roles.join(", ")}`})); } catch (e) { return []; } };
function openVoiceSheet() {
  NV = {authors: [], exclude: new Set(), works: []};
  $("nvName").value = ""; $("nvWorks").style.display = "none"; $("nvCreate").disabled = true;
  $("nvWorksHead").textContent = "Type an author's name; pick from your library with ↑↓ and ↵. Add more than one if you like.";
  makeAC($("nvAuthorsAC"), {placeholder: "Author, e.g. Deleuze", chipIcon: "user", chips: () => NV.authors, debounce: 200, fetch: creatorFetch,
    add: v => { if (!NV.authors.includes(v)) NV.authors.push(v); nvPreview(); }, remove: i => { NV.authors.splice(i, 1); nvPreview(); }, free: v => v});
  openModal("voiceSheet");
}
async function nvPreview() {
  $("nvCreate").disabled = !NV.authors.length;
  if (!NV.authors.length) { $("nvWorks").style.display = "none"; return; }
  $("nvWorksHead").textContent = "Finding works…";
  try {
    const p = await api("/api/voices/preview", {method: "POST", body: JSON.stringify({authors: NV.authors})});
    NV.works = p.works;
    $("nvWorksHead").innerHTML = `<b style="color:var(--text)">${p.n_works} work${p.n_works === 1 ? "" : "s"}</b> by ${esc(NV.authors.join("; "))}. Untick any to leave out.`;
    $("nvWorks").style.display = p.n_works ? "" : "none";
    $("nvWorks").innerHTML = p.works.map(w => `<label class="${NV.exclude.has(w.key) ? "out" : ""}"><input type="checkbox" data-k="${w.key}" ${NV.exclude.has(w.key) ? "" : "checked"}><span dir="auto">${esc(w.authors)} (${esc(w.year)}) ${esc(w.title)}${w.language ? ` <span class="muted">· ${esc(w.language)}</span>` : ""}</span></label>`).join("");
  } catch (e) { $("nvWorksHead").innerHTML = `<span class="err">${esc(e.message)}</span>`; }
}
$("nvWorks").addEventListener("change", e => { const k = e.target.dataset.k; if (!k) return; e.target.checked ? NV.exclude.delete(k) : NV.exclude.add(k); e.target.closest("label").classList.toggle("out", !e.target.checked); });
async function createVoice() {
  if (!NV.authors.length) return;
  const name = $("nvName").value.trim() || NV.authors[0].split(",")[0];
  try { const v = await api("/api/voices", {method: "POST", body: JSON.stringify({name, authors: NV.authors, exclude: [...NV.exclude]})});
    closeModal(); await loadVoices(); openVoice(v.id); ok(`Voice “${v.name}” built from ${v.n_works} works. Draft a profile from the texts, or write one.`, true); }
  catch (e) { $("nvWorksHead").innerHTML = `<span class="err">${esc(e.message)}</span>`; if (/already/.test(e.message)) $("nvName").focus(); }
}
let vAC;
async function openVoice(id) {
  let v; try { v = await api(`/api/voices/${id}`); } catch (e) { return errN(e.message); }
  S.voiceOpen = id; S.voiceEdit = v; showView("voiceView"); clog("view.voice", {id});
  $("vTitle").textContent = v.name; $("vName").value = v.name; $("vSlug").value = v.slug;
  $("vProfile").value = v.profile || ""; $("vNotes").value = v.notes || "";
  vAC = makeAC($("vAuthorsAC"), {placeholder: "Add an author", chipIcon: "user", chips: () => S.voiceEdit.authors, debounce: 200, fetch: creatorFetch,
    add: val => patchVoice({authors: [...S.voiceEdit.authors, val]}), remove: i => patchVoice({authors: S.voiceEdit.authors.filter((x, j) => j !== i)}), free: x => x});
  renderVoiceWorks(); loadVoices(); paintKeys($("voiceView"));
}
function renderVoiceWorks() {
  const v = S.voiceEdit, all = [...v.works.map(w => ({...w, inc: true})), ...v.excluded_works.map(w => ({...w, inc: false}))];
  $("vWorksHead").textContent = `Works (${v.works.length} in, ${v.excluded_works.length} left out)`;
  $("vWorks").innerHTML = all.map(w => `<label class="${w.inc ? "" : "out"}"><input type="checkbox" data-k="${w.key}" ${w.inc ? "checked" : ""}><span dir="auto">${esc(w.authors)} (${esc(w.year)}) ${esc(w.title)}${w.coauthors && w.coauthors.length ? ` <span class="muted">· with ${esc(w.coauthors.join(", "))}</span>` : ""}${w.language ? ` <span class="muted">· ${esc(w.language)}</span>` : ""}${w.added ? ` <span class="via">added</span>` : ""}</span></label>`).join("") || `<div class="note" style="padding:6px">No works yet.</div>`;
}
$("vWorks").addEventListener("change", e => { const k = e.target.dataset.k; if (k) voiceWork(k, e.target.checked); });
async function patchVoice(fields) {
  try { S.voiceEdit = await api(`/api/voices/${S.voiceEdit.id}`, {method: "PATCH", body: JSON.stringify(fields)});
    vAC && vAC.redraw(); renderVoiceWorks(); loadVoices(); $("vTitle").textContent = S.voiceEdit.name; return true; }
  catch (e) { errN(e.message); return false; }
}
async function voiceWork(key, include) {
  const v = S.voiceEdit, inc = new Set(v.include || []), exc = new Set(v.exclude || []);
  if (include) { exc.delete(key); if (!v.works.some(w => w.key === key)) inc.add(key); } else { inc.delete(key); exc.add(key); }
  await patchVoice({include: [...inc], exclude: [...exc]});
}
async function saveVoice() { if (await patchVoice({name: $("vName").value, slug: $("vSlug").value, profile: $("vProfile").value, notes: $("vNotes").value})) ok("Voice saved.", true); }
async function draftVoice() {
  if ($("vProfile").value.trim() && !confirm("Replace the current profile with a new draft from the texts? (Copy it first if you want to keep it.)")) return;
  const b = $("vDraft"); b.disabled = true;
  try {
    // A round stops when its searches (Settings → Voices) run out; then ask whether to go on from the draft so far.
    let r = await api(`/api/voices/${S.voiceEdit.id}/draft`, {method: "POST", body: JSON.stringify({})});
    $("vProfile").value = r.profile; await patchVoice({profile: r.profile});
    while (r.exhausted && confirm(`The ${r.searches} library searches for this round ran out before every work was read. The draft so far is saved.\n\nGo on with another round?`)) {
      r = await api(`/api/voices/${S.voiceEdit.id}/draft`, {method: "POST", body: JSON.stringify({previous: r.profile})});
      $("vProfile").value = r.profile; await patchVoice({profile: r.profile});
    }
    ok(r.exhausted ? "Draft saved, with some works not yet read." : "Profile drafted and saved. Edit it as you like.", true);
  }
  catch (e) { errN(e.message); }
  b.disabled = false;
}
async function deleteVoice() { await deleteVoiceById(S.voiceEdit.id); }
async function deleteVoiceById(id) {
  const v = S.voices.find(x => x.id === id) || S.voiceEdit; if (!v) return;
  if (!confirm(`Delete the voice “${v.name}”? Conversations keep their answers.`)) return;
  try { await api(`/api/voices/${id}`, {method: "DELETE", quiet: true}); if (S.voiceOpen === id) { S.voiceOpen = null; showChat(); } await loadVoices(); ok(`Voice “${v.name}” deleted.`, true); } catch (e) { errN(e.message); }
}
function useVoice() { const id = S.voiceEdit.id; showChat(); loadVoices().then(() => setVoice(id)); }

/* =====================================================================
   views: chat, settings, voice editor
   ===================================================================== */
function showView(id) {
  S.screen = id === "settings" ? "settings" : id === "voiceView" ? "voice" : id === "ctxView" ? "ctxview" : "chat";
  ["settings", "voiceView", "ctxView"].forEach(x => $(x).style.display = x === id ? "block" : "none");
  $("log").style.display = $("composer").style.display = id ? "none" : "";
  if (id !== "voiceView") S.voiceOpen = null;
  loadVoices();
}
function showChat() { showView(null); embedLeftEmpty(); }
function showSettings(tab) {
  // Inside the Mac app, Settings is the app's own window: a page there (a voice, a context) asks the app to open it.
  if (S.embedKind && S.embedKind !== "settings") {
    try { window.webkit.messageHandlers.ibid.postMessage("settings:" + (tab || "appearance")); } catch (x) {}
    return;
  }
  showView("settings"); renderSwatches(); settingsTab(tab || S.settingsTab || "appearance"); }
document.querySelector(".stabs").addEventListener("click", e => { const b = e.target.closest(".tab"); if (b) settingsTab(b.dataset.pane); });
function settingsTab(t) {
  S.settingsTab = t;
  document.querySelectorAll(".stabs .tab").forEach(b => b.classList.toggle("on", b.dataset.pane === t));
  document.querySelectorAll(".pane").forEach(p => p.classList.toggle("on", p.id === "pane-" + t));
  if (t === "index") loadIndexSettings();
  if (t === "snapshot") loadMaintenance();
  if (t === "feedback") loadFeedback();
  if (t === "activity") loadActivity();
  if (t === "hotkeys") renderHotkeys();
  if (t === "appearance") document.querySelectorAll("input[name=nmode]").forEach(r => r.checked = r.value === (S.prefs.notices_mode || "minimal"));
}

/* ---------- hotkeys editor ---------- */
function renderHotkeys() {
  const f = ($("hkFilter").value || "").toLowerCase();
  const used = {}; CMDS.forEach(c => { const k = hk(c.id); if (k) (used[k] = used[k] || []).push(c.name); });
  $("hklist").innerHTML = CMDS.filter(c => !f || c.name.toLowerCase().includes(f)).map(c => {
    const k = hk(c.id), conflict = k && used[k].length > 1;
    const custom = (S.prefs.hotkeys || {})[c.id] !== undefined;
    return `<div class="hk">${icon(c.icon)}<span>${esc(c.name)}</span>
      <button class="combo ${k ? "" : "none"}" data-hk="${c.id}" data-tip="Click, then press the new keys">${k ? esc(showKey(k)) : "Not set"}</button>
      <span class="hkacts">${custom ? `<button class="ib" data-tip="Back to the default${c.key ? " (" + esc(showKey(c.key)) + ")" : ""}" data-reset="${c.id}">${icon("refresh", 14)}</button>` : ""}
        ${k ? `<button class="ib" data-tip="Remove the shortcut" data-clear="${c.id}">${icon("x", 14)}</button>` : ""}</span>
      ${conflict ? `<div class="conf">Also used by: ${esc(used[k].filter(n => n !== c.name).join(", "))}</div>` : ""}</div>`;
  }).join("");
}
$("hkFilter").addEventListener("input", renderHotkeys);
$("hklist").addEventListener("click", e => {
  const b = e.target.closest("[data-hk],[data-reset],[data-clear]"); if (!b) return;
  if (b.dataset.reset) { delete S.prefs.hotkeys[b.dataset.reset]; saveHotkeys(); return; }
  if (b.dataset.clear) { S.prefs.hotkeys[b.dataset.clear] = ""; saveHotkeys(); return; }
  const id = b.dataset.hk; b.classList.add("rec"); b.textContent = "Press keys…"; S.recording = true;
  const on = ev => {
    ev.preventDefault(); ev.stopPropagation();
    if (["Meta", "Shift", "Alt", "Control"].includes(ev.key)) return;
    removeEventListener("keydown", on, true); S.recording = false;
    if (ev.key === "Escape") return renderHotkeys();
    if (ev.key === "Backspace" || ev.key === "Delete") { S.prefs.hotkeys[id] = ""; return saveHotkeys(); }
    const c = comboOf(ev); if (!c) return renderHotkeys();
    S.prefs.hotkeys[id] = c; saveHotkeys();
  };
  addEventListener("keydown", on, true);
});
async function saveHotkeys() {
  renderHotkeys(); paintKeys();
  try { await api("/api/ui", {method: "POST", body: JSON.stringify({key: "hotkeys", value: S.prefs.hotkeys}), quiet: true}); ok("Hotkey saved."); } catch (e) { errN(e.message); }
}

/* ---------- index settings ---------- */
async function loadIndexSettings() {
  $("slist").innerHTML = `<p class="muted">Reading…</p>`;
  try {
    const d = await api("/api/index/settings");
    // Tabs, as in the screenshot the researcher sent: what is indexed, the vault, OCR, and when it runs. Each setting is a card.
    const GROUPS = [["Library", ["PDF_DIR", "EMBED_MODEL", "COVERAGE", "PDF_MAX_PAGES", "MAX_CHUNKS"]], ["Vault", ["NOTES_ENABLED", "VAULT_DIR", "NOTES_EXCLUDE"]],
                    ["OCR", ["OCR_ENABLED", "OCR_LANGS", "BACKUP_ENABLED", "BACKUP_DIR"]], ["Schedule", ["SCHEDULE", "RUN_WEEKDAY", "RUN_HOUR", "RUN_AT_LOGIN"]]];
    const DESC = {
      PDF_DIR: "Where Zotero keeps the PDFs to index.", EMBED_MODEL: "The Ollama model that turns passages into meaning for search.",
      COVERAGE: "How much of each PDF is indexed.", PDF_MAX_PAGES: "Longer PDFs are indexed up to this many pages.", MAX_CHUNKS: "The most passages kept per item.",
      NOTES_ENABLED: "Index your notes so answers can find them by meaning, not only by words.",
      VAULT_DIR: "Set from the vault chosen above, as Obsidian reports it. The notes index reads the notes from here.",
      NOTES_EXCLUDE: "Vault folders the notes index skips.",
      OCR_ENABLED: "Read the text of scanned PDFs.", OCR_LANGS: "The languages OCR reads, e.g. eng+fra+fas.",
      BACKUP_ENABLED: "Keep a copy of each PDF before OCR changes it.", BACKUP_DIR: "Where those copies go.",
      SCHEDULE: "How often the index updates itself.", RUN_WEEKDAY: "The day of a weekly update.", RUN_HOUR: "The hour it runs.", RUN_AT_LOGIN: "Also update when you log in.",
    };
    const groupOf = k => (GROUPS.find(g => g[1].includes(k)) || ["Other"])[0];
    const names = [...GROUPS.map(g => g[0]), ...(d.available && d.settings.some(x => groupOf(x.key) === "Other") ? ["Other"] : [])];
    S.idxTab = names.includes(S.idxTab) ? S.idxTab : names[0];
    const card = s => {
      const input = s.options && s.kind === "choice"
        ? `<select class="f" id="set-${s.key}">${s.options.map(o => `<option ${o === s.value ? "selected" : ""}>${o}</option>`).join("")}</select>`
        : `<input class="f" id="set-${s.key}" value="${esc(s.value)}" ${s.options ? `list="opts-${s.key}"` : ""}>${s.options ? `<datalist id="opts-${s.key}">${s.options.map(o => `<option>${o}</option>`).join("")}</datalist>` : ""}`;
      const field = s.key === "VAULT_DIR" ? input.replace('<input class="f"', '<input class="f" readonly')
        : s.kind === "path" ? `<div style="display:flex;gap:6px;min-width:0">${input.replace('<input class="f"', '<input class="f" readonly')}<button class="btn" type="button" onclick="pickInto('set-${s.key}', 'folder')">${icon("folder", 14)}Choose…</button></div>` : input;
      return `<div class="scard"><label for="set-${s.key}">${esc(s.label)}${s.needs_rebuild ? ' <span class="muted">(rebuild)</span>' : ""}</label>${DESC[s.key] ? `<div class="sdesc">${esc(DESC[s.key])}</div>` : ""}${field}</div>`;
    };
    const vaultCard = `<div class="scard"><label for="vaultPick">Obsidian vault</label><div class="sdesc">Ibid. reaches your notes through Obsidian's command line, so Obsidian must be running. Turn the command line on in Obsidian: Settings → General → Command line interface.</div><select class="f" id="vaultPick" disabled><option>Asking Obsidian…</option></select></div>`;
    $("slist").innerHTML = !d.available ? `<p class="err">Ibid.'s index isn't set up on this Mac yet.</p>` :
      `<div class="itabs" role="tablist">${names.map(n => `<button role="tab" class="itab" aria-selected="${n === S.idxTab}" data-g="${n}">${esc(n)}</button>`).join("")}</div>` +
      names.map(n => `<div class="igroup" data-g="${n}" ${n === S.idxTab ? "" : "hidden"}>${n === "Vault" ? vaultCard : ""}${d.settings.filter(x => groupOf(x.key) === n).map(card).join("")}</div>`).join("")
      + `<div style="display:flex;gap:10px;align-items:center;margin-top:12px"><button class="btn primary" id="idxSave" onclick="saveIndexSettings()" disabled>Save changes</button><span class="muted" id="idxDirty" style="font-size:12px"></span></div>`;
    const showTab = n => { S.idxTab = n; document.querySelectorAll("#slist .itab").forEach(b => b.setAttribute("aria-selected", String(b.dataset.g === n))); document.querySelectorAll("#slist .igroup").forEach(g => g.hidden = g.dataset.g !== n); };
    document.querySelectorAll("#slist .itab").forEach(b => {
      b.onclick = () => showTab(b.dataset.g);
      b.onkeydown = e => {  // ←→ move between the tabs
        if (e.key !== "ArrowLeft" && e.key !== "ArrowRight") return;
        const bs = [...document.querySelectorAll("#slist .itab")], i = bs.indexOf(b), j = Math.max(0, Math.min(bs.length - 1, i + (e.key === "ArrowRight" ? 1 : -1)));
        bs[j].focus(); showTab(bs[j].dataset.g); e.preventDefault();
      };
    });
    if (d.available) loadVaults();
    S.idxOrig = Object.fromEntries((d.settings || []).map(s => [s.key, s.value ?? ""])); S.idxRb = Object.fromEntries((d.settings || []).map(s => [s.key, s.needs_rebuild]));
    $("slist").oninput = $("slist").onchange = idxDirty;
  } catch (e) { $("slist").innerHTML = `<p class="err">${esc(e.message)}</p>`; }
}
/* the vault: chosen among those Obsidian knows (through its command line) */
async function loadVaults() {
  const sel = $("vaultPick"); if (!sel) return;
  try {
    const v = await api("/api/vaults", {quiet: true});
    if (!v.cli) { sel.innerHTML = `<option>Obsidian's command line is off</option>`; return; }
    if (v.error) { sel.innerHTML = `<option>${esc(v.error)}</option>`; return; }
    sel.innerHTML = `<option value="">Obsidian's active vault</option>` + v.vaults.map(n => `<option ${n === v.selected ? "selected" : ""}>${esc(n)}</option>`).join("");
    sel.disabled = false;
    sel.onchange = async () => {
      try {
        const r = await api("/api/vaults/select", {method: "POST", body: JSON.stringify({name: sel.value})});
        ok(r.path ? `Vault: ${sel.value || "the active one"} (${r.path}).` : `Vault: ${sel.value || "the active one"}.`, true);
        if (r.path && $("set-VAULT_DIR")) { $("set-VAULT_DIR").value = r.path; S.idxOrig.VAULT_DIR = r.path; }
      } catch (e) { errN(e.message); }
    };
  } catch (e) { sel.innerHTML = `<option>${esc(e.message)}</option>`; }
}
async function loadIndexStatus() {
  const pre = $("istatus"); pre.style.display = ""; pre.textContent = "Reading the whole index… (the rest of the app keeps working)";
  try { pre.textContent = (await api("/api/index/status", {quiet: true})).text; } catch (e) { pre.textContent = e.message; }
}
async function pickInto(id, kind) {
  try {
    const r = await api("/api/pick", {method: "POST", body: JSON.stringify({kind})});
    if (r.path) { $(id).value = r.path.replace(/\/$/, ""); idxDirty(); }
  } catch (e) { errN(e.message); }
}
const idxChanged = () => Object.keys(S.idxOrig || {}).filter(k => $("set-" + k) && $("set-" + k).value !== S.idxOrig[k]);
function idxDirty() { const n = idxChanged().length; $("idxSave").disabled = !n; $("idxDirty").textContent = n ? `${n} unsaved change${n > 1 ? "s" : ""}` : ""; }
async function saveIndexSettings() {
  const keys = idxChanged(); if (!keys.length) return;
  if (keys.some(k => S.idxRb[k]) && !confirm("Some of these only affect existing passages after a full rebuild of the index, which takes many hours. Save anyway?")) return;
  for (const key of keys) {
    const value = $("set-" + key).value;
    try { await api("/api/index/settings", {method: "POST", body: JSON.stringify({key, value})}); S.idxOrig[key] = value; }
    catch (e) { errN(`${key}: ${e.message}`); break; }
  }
  idxDirty(); ok(`Saved ${keys.length} setting${keys.length > 1 ? "s" : ""}.`, true);
}

/* ---------- snapshot and maintenance ---------- */
let maintT;
async function loadMaintenance() {
  clearTimeout(maintT);
  let d; try { d = await api("/api/maintenance"); } catch (e) { $("snapInfo").innerHTML = `<span class="err">${esc(e.message)}</span>`; return; }
  renderSnapInfo(d.snapshot); renderJob(d.job); renderHistory(d.history);
  const running = d.job && !d.job.finished;
  ["btnUpdate", "btnExport", "btnImport"].forEach(id => $(id).disabled = running || (d.snapshot && d.snapshot.busy));
  $("btnCancel").style.display = running ? "" : "none";
  if (S.screen === "settings" && S.settingsTab === "snapshot" && (running || (d.snapshot && d.snapshot.busy))) maintT = setTimeout(loadMaintenance, running ? 1000 : 5000);
}
function renderSnapInfo(s) {
  if (!s || s.error) { $("snapInfo").innerHTML = `<span class="err">${esc((s && s.error) || "Couldn't read the index version.")}</span>`; return; }
  const i = s.index || {};
  $("snapInfo").innerHTML = (i.id ? `<div class="big">Version ${esc(i.id)}</div><div class="muted" style="margin-bottom:8px">Made ${fmtFull(i.created)} on ${esc(i.host)}</div>
    <div class="kv"><div>Items in the index</div><div>${i.items ?? "?"}</div><div>Passages</div><div>${i.passages ?? "?"}</div>
      <div>Text extraction failed</div><div>${i.failed ?? "?"} item(s)</div>
      <div>OCR on this Mac</div><div>${s.ocr.enabled ? `on · ${s.ocr.done} PDFs OCR'd, ${s.ocr.failed} failed` : "off (the other Mac OCRs)"}</div>
      <div>Obsidian notes</div><div>${i.notes ? `${i.notes.notes ?? "?"} notes, ${i.notes.passages ?? "?"} passages` : "not indexed (Settings → Index)"}</div>
      <div>Embedding · coverage</div><div>${esc(i.embedding_model)} · ${esc(i.coverage)}</div>
      <div>Copy Ibid. searches</div><div>${s.read_copy && s.read_copy.id ? esc(s.read_copy.id) + (s.read_copy.id !== i.id ? ' <span class="err">(older than the index)</span>' : "") : '<span class="err">none yet: searches use the live index</span>'}</div></div>`
    : `<div class="big">No version yet</div><div class="muted">The index gets a version (and Ibid. its own copy to search) after the next successful update.</div>`) +
    (s.busy ? `<div id="jobsBox" style="margin-top:8px;color:var(--warn)">An update or OCR is running (started outside Ibid.).</div>` : "");
  if (s.busy) showJobs();
}
/* what exactly is running, for how long, and a way to stop it (a stuck job otherwise looks like a busy index for days) */
async function showJobs() {
  try {
    const jobs = await api("/api/index/jobs", {quiet: true});
    if (!$("jobsBox")) return;
    $("jobsBox").innerHTML = !jobs.length ? "" : `<div>Running on this Mac, started outside Ibid.:</div>` + jobs.map(j =>
      `<div style="display:flex;gap:10px;align-items:center;margin-top:6px;color:var(--text)"><span class="muted" style="min-width:110px">for ${esc(fmtElapsed(j.elapsed))}</span>
        <code style="flex:1;min-width:0;overflow:hidden;text-overflow:ellipsis;white-space:nowrap" title="${esc(j.command)}">${esc(j.command)}</code>
        <button class="btn" onclick="stopJob(${j.pid})">Stop</button></div>`).join("");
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
const ST_ICON = {done: "check", failed: "x", warning: "flag", running: "refresh", pending: "history", skipped: "minus", cancelled: "minus"};
function renderJob(j) {
  if (!j) { $("job").innerHTML = ""; return; }
  const counts = c => Object.entries(c || {}).filter(([k, v]) => v !== null && v !== undefined && k !== "workspaces").map(([k, v]) => `${k.replace(/_/g, " ")} ${esc(v)}`).join(" · ");
  $("job").innerHTML = `<div class="card"><div style="display:flex;justify-content:space-between"><b>${esc(j.title)}</b>
      <span class="muted">${j.finished ? `${esc(j.result)} · ${fmtDur(j.finished - j.started)}` : `running · ${fmtDur(Date.now() / 1000 - j.started)}`}</span></div>
    ${!j.finished ? `<div class="jobbar"><div class="bar ${j.progress && j.progress.pct != null ? "" : "ind"}"><i style="width:${(j.progress && j.progress.pct) || 0}%"></i></div><div class="note">${esc(((j.progress && j.progress.text) || "").replace(/corpus-query/g, "index tool"))}</div></div>` : ""}
    ${j.stages.map(s => `<div class="stage st-${s.status}"><span class="si">${icon(ST_ICON[s.status] || "history", 14)}</span><span>${esc(s.name)}</span><span class="muted">${esc(s.message || "")}${counts(s.counts) ? " · " + counts(s.counts) : ""}</span></div>`).join("")}
    <details ${j.finished ? "" : "open"} style="margin-top:6px"><summary class="muted" style="cursor:pointer;font-size:12px">Log</summary><pre id="jobtail">${esc((j.tail || []).join("\n").replace(/corpus-query/g, "index tool"))}</pre></details></div>`;
  const pre = $("jobtail"); if (pre) pre.scrollTop = pre.scrollHeight;
}
function renderHistory(h) {
  $("hist").innerHTML = h && h.length ? `<table class="t"><tr><th>When</th><th>Task</th><th>Result</th><th>Took</th><th></th></tr>` +
    h.map(r => `<tr><td>${fmtFull(r.started)}</td><td>${esc(r.title)}</td><td class="${r.result === "ok" ? "" : r.result === "warnings" ? "muted" : "err"}">${esc(r.result)}</td><td>${r.finished ? fmtDur(r.finished - r.started) : ""}</td>
      <td><a style="color:var(--accent);cursor:pointer" onclick="openRunLog('${r.id}')">log</a></td></tr>`).join("") + `</table>` : "No runs yet.";
}
async function openRunLog(id) {
  const r = await fetch(`/api/maintenance/log/${id}`, {headers: {"X-RC-Token": TOKEN || ""}});
  const w = window.open("", "_blank"); if (w) { w.document.title = "Log " + id; w.document.body.innerHTML = `<pre style="white-space:pre-wrap;font:12px ui-monospace,monospace">${esc((await r.text()).replace(/corpus-query/g, "index tool"))}</pre>`; }
}
async function startUpdate() {
  try { await api("/api/maintenance/update", {method: "POST", quiet: true}); if (S.settingsTab === "snapshot") loadMaintenance(); status(); watchJob();
    } catch (e) { errN(e.message); }
}
/* a progress card that stays while a snapshot task runs: bar + what is happening; click for details */
let progN = null;
function progressCard(j) {
  const p = j.progress || {}, pct = p.pct;
  if (!progN || !progN.isConnected) {
    progN = document.createElement("div");
    progN.className = "notice prog"; progN.setAttribute("role", "status");
    progN.onclick = () => showSettings("snapshot");
    $("notices").appendChild(progN);
  }
  progN.innerHTML = `<div class="ph">${icon(j.kind === "update" ? "refresh" : j.kind === "import" ? "import" : "export", 14)}<span style="flex:1">${esc(j.title)}</span><span>${pct != null ? Math.round(pct) + "%" : ""}</span></div>
    <div class="bar ${pct == null ? "ind" : ""}"><i style="width:${pct || 0}%"></i></div><div class="pt" dir="auto">${esc((p.text || "").replace(/corpus-query/g, "index tool"))}</div>`;
}
let watching = false;
async function watchJob() {
  if (watching) return; watching = true;
  const seen = {};
  while (true) {
    let d; try { d = await api("/api/maintenance/job"); } catch (e) { break; }
    const j = d.job; if (!j) break;
    if (!j.finished) progressCard(j);
    for (const st of j.stages) {
      const key = j.id + st.id;
      if (seen[key] !== undefined && seen[key] !== st.status && ["done", "failed", "warning"].includes(st.status)) {
        const msg = `${j.title} · ${st.name}: ${st.status}${st.message ? " — " + st.message : ""}`;
        notice(msg, {level: st.status === "done" ? "info" : st.status === "warning" ? "warn" : "error"});
      }
      seen[key] = st.status;
    }
    if (S.screen === "settings" && S.settingsTab === "snapshot") { renderJob(j); }
    if (j.finished) {
      if (progN) { dismiss(progN); progN = null; }
      if (S.jobAnnounced !== j.id) {
        S.jobAnnounced = j.id;
        const m = `${j.title} finished${j.result === "ok" ? "" : ": " + j.result} (${fmtDur(j.finished - j.started)}).`;
        notice(j.result === "ok" ? m : m + " See Settings → Snapshot.", {level: j.result === "ok" ? "ok" : j.result === "failed" ? "error" : "warn", important: true});
        if (S.settingsTab === "snapshot") loadMaintenance();
      }
      break;
    }
    await new Promise(r => setTimeout(r, 1000));
  }
  watching = false; status();
}
async function cancelJob() {
  if (!confirm("Cancel the running task? An interrupted index update resumes where it stopped next time.")) return;
  try { await api("/api/maintenance/cancel", {method: "POST", quiet: true}); notice("Cancelling…", {level: "warn"}); } catch (e) { errN(e.message); }
}
async function pickPath(kind, ask) {
  try { return (await api("/api/pick", {method: "POST", body: JSON.stringify({kind})})).path; }
  catch (e) { if (e.status === 501) return prompt(ask); errN(e.message); return null; }
}
async function takeSnapshot() {
  if (!S.prefs.snapshot_dir) return exportSnap();
  return exportSnap(S.prefs.snapshot_dir);
}
async function exportSnap(dest) {
  if (!dest) {
    dest = await pickPath("folder", "Folder to write the snapshot to (full path):"); if (!dest) return;
    S.prefs.snapshot_dir = dest;
    api("/api/ui", {method: "POST", body: JSON.stringify({key: "snapshot_dir", value: dest}), quiet: true}).catch(() => {});
  }
  try { await api("/api/snapshot/export", {method: "POST", body: JSON.stringify({path: dest}), quiet: true}); watchJob(); if (S.settingsTab === "snapshot") loadMaintenance();
    } catch (e) { errN(e.message); }
}
async function importSnap() {
  const file = await pickPath("file", "Snapshot file to import (full path to the .cqsnap file):"); if (!file) return;
  let info;
  try { info = await api("/api/snapshot/inspect", {method: "POST", body: JSON.stringify({path: file})}); } catch (e) { return errN(e.message); }
  if (info.error) return errN(info.error);
  const sn = info.snapshot, cur = info.current || {};
  const what = `Snapshot ${sn.id}\nmade ${fmtFull(sn.created)} on ${sn.host}\n${sn.items ?? "?"} items, ${sn.passages ?? "?"} passages, ${Math.round((sn.size_kb || 0) / 1024)} MB\n\nThis Mac: ${cur.id || "no versioned index"}${cur.created ? " (" + fmtFull(cur.created) + ")" : ""}`;
  let force = false;
  if (info.relation === "older") { if (!confirm(`⚠️ This snapshot is OLDER than this Mac's index.\n\n${what}\n\nInstalling it replaces the newer index (kept for rollback). Install anyway?`)) return; force = true; }
  else if (info.relation === "same") { if (!confirm(`This Mac already has this version.\n\n${what}\n\nReinstall it?`)) return; force = true; }
  else if (!confirm(`Install this snapshot?\n\n${what}\n\nThis Mac's current index is kept for rollback.`)) return;
  try { await api("/api/snapshot/import", {method: "POST", body: JSON.stringify({path: file, force}), quiet: true}); watchJob(); if (S.settingsTab === "snapshot") loadMaintenance();
    } catch (e) { errN(e.message); }
}

/* ---------- activity ---------- */
function techLine(e) {
  const skip = new Set(["t", "kind", "level", "msg", "trace"]);
  return Object.entries(e).filter(([k]) => !skip.has(k)).map(([k, v]) => `${k}=${typeof v === "object" ? JSON.stringify(v) : v}`).join(" ").slice(0, 300);
}
$("actTech").addEventListener("change", () => loadActivity());
async function loadActivity() {
  try {
    const d = await api(`/api/activity?limit=500&technical=${$("actTech").checked}`);
    $("actlist").innerHTML = d.events.map(e => `<div class="act ${esc(e.level || "info")}"><span class="muted">${esc(fmtFull(e.t))}</span><span class="lv"></span>
      <span dir="auto">${e.msg ? esc(e.msg.replace(/corpus-query/g, "index tool")) : ""}${$("actTech").checked ? `<div class="tech">${esc(e.kind)} ${esc(techLine(e))}</div>` : ""}</span></div>`).join("") || `<p class="muted">Nothing yet.</p>`;
  } catch (e) { $("actlist").innerHTML = `<p class="err">${esc(e.message)}</p>`; }
}

/* ---------- feedback ---------- */
function openFeedback() { $("fbText").value = ""; openModal("fbSheet"); clog("feedback.open"); }
$("fbText").addEventListener("keydown", e => { if (e.key === "Enter" && (e.metaKey || e.ctrlKey)) { e.preventDefault(); sendFeedback(); } });
function viewState() {
  const rows = [...document.querySelectorAll("#log .row")];
  return {screen: S.screen, settingsTab: S.settingsTab, context: S.ctx.map(a => a.type + (a.id ? ":" + a.id : "")), conversation: S.conv,
    busy: S.busy, controls: controlsNow(), right_tab: S.insp, layout: S.prefs.layout, modals: S.modals.map(m => m.id),
    messages_on_screen: rows.length, empty_bubbles: rows.filter(r => !r.querySelector(".bubble").innerText.trim()).length,
    typing_indicators: document.querySelectorAll(".typing").length, window: [innerWidth, innerHeight], url_has_key: !!TOKEN,
    user_agent: navigator.userAgent, last_bubble: rows.length ? rows[rows.length - 1].querySelector(".bubble").innerText.slice(0, 200) : null};
}
async function sendFeedback() {
  const text = $("fbText").value.trim(); if (!text) return $("fbText").focus();
  try { await api("/api/feedback", {method: "POST", body: JSON.stringify({text, client_log: LOG, view: viewState()})});
    closeModal(); notice("Saved as feedback, with the app's logs. Find it under Settings → Feedback.", {level: "ok", important: true}); if (S.settingsTab === "feedback" && S.screen === "settings") loadFeedback(); }
  catch (e) { errN(e.message); }
}
async function loadFeedback() {
  try { const l = await api("/api/feedback", {quiet: true});
    $("fblist").innerHTML = l.length ? l.map(f => `<label class="fbr"><input type="checkbox" class="fbsel" value="${esc(f.id)}"><span><span class="muted" style="font-size:11.5px">${esc(f.heading)}${f.logs ? " · logs attached" : ""}</span><br><span dir="auto">${esc(f.text)}</span></span></label>`).join("") : `<p class="muted">No reports yet.</p>`;
    $("fbAll").checked = false; fbButtons(); }
  catch (e) { $("fblist").innerHTML = `<p class="err">${esc(e.message)}</p>`; }
}
const fbChosen = () => [...document.querySelectorAll(".fbsel:checked")].map(x => x.value);
function fbButtons() { const n = fbChosen().length; $("fbExport").disabled = $("fbDelete").disabled = !n; $("fbExport").lastChild.textContent = n ? `Export ${n} selected` : "Export selected"; }
$("fblist").addEventListener("change", fbButtons);
$("fbAll").addEventListener("change", () => { document.querySelectorAll(".fbsel").forEach(x => x.checked = $("fbAll").checked); fbButtons(); });
async function exportFeedback() {
  try { const r = await api("/api/feedback/export", {method: "POST", body: JSON.stringify({ids: fbChosen(), logs: $("fbLogs").checked})});
    notice(`${r.entries} report${r.entries === 1 ? "" : "s"} exported: ${r.zip}`, {level: "ok", important: true}); } catch (e) { errN(e.message); }
}
async function deleteFeedback() {
  const ids = fbChosen(); if (!ids.length || !confirm(`Delete ${ids.length} report${ids.length === 1 ? "" : "s"} and their logs?`)) return;
  try { const r = await api("/api/feedback/delete", {method: "POST", body: JSON.stringify({ids})}); ok(`${r.deleted} report(s) deleted.`, true); loadFeedback(); } catch (e) { errN(e.message); }
}

/* ---------- status ---------- */
async function status() {
  try {
    const s = await api("/api/status");
    if (S.offline) { dismiss(S.offline); S.offline = null; ok("Reconnected to Ibid.'s server.", true); }
    if (s.records_ingested) notice(`${s.records_ingested} change${s.records_ingested === 1 ? "" : "s"} arrived from your other Mac.`);
    const L = S.lastStatus;
    if (L) {
      if (s.update_running && !L.update_running && !s.maintenance) notice("An index update started outside Ibid. Answers keep using the current copy until it finishes.");
      if (!s.update_running && L.update_running && !s.maintenance) notice("The index update finished; the new index is in use.");
      if (s.maintenance && !watching) watchJob();
      if (s.engine === "claude not found" && L.engine !== s.engine) errN("Claude Code wasn't found: questions can't be answered. Install it and sign in (run `claude` in Terminal).");
    } else {
      if (s.engine === "claude not found") errN("Claude Code wasn't found: questions can't be answered. Install it and sign in (run `claude` in Terminal).");
      if (s.update_running && !s.read_copy) warnN("An index update is running and Ibid. has no copy of its own yet: searches may be slow until it finishes.");
      if (s.maintenance) watchJob();
    }
    const notesChanged = !!S.notesInfo !== !!s.notes;
    S.lastStatus = s; S.notesInfo = s.notes;
    if (notesChanged && S.insp === "env") renderEnvTab();
    const parts = [s.pending_downloads ? `${s.pending_downloads} change(s) syncing` : "Synced",
      s.maintenance ? s.maintenance.toLowerCase() + "…" : s.update_running ? "index updating" : "index ready",
      s.engine.includes("/") || s.engine === "test" ? (s.engine === "test" ? "test engine" : "Claude ready") : "no Claude"];
    $("status").textContent = parts.join(" · "); $("status").dataset.tip = "Activity log · Ibid. " + s.version;
    $("dot").className = "dot" + (s.maintenance || s.update_running || s.pending_downloads ? " busy" : "") + (s.engine === "claude not found" || (s.update_running && !s.read_copy) ? " bad" : "");
  } catch (e) {
    $("status").textContent = "not connected"; $("dot").className = "dot bad";
    if (!S.offline) S.offline = notice("Lost connection to Ibid.'s server. Is the Terminal window with `ibid serve` still open? Retrying…", {level: "error"});
  }
}

/* ---------- page preview on hovering a citation ---------- */
let peekT, peekHide, peekFor = null;
document.addEventListener("mouseover", e => {
  const a = e.target.closest && e.target.closest(".cite[data-key]");
  if (!a) return;
  clearTimeout(peekHide); clearTimeout(peekT);
  peekT = setTimeout(() => showPeek(a), 250);
});
document.addEventListener("mouseout", e => { const a = e.target.closest && e.target.closest(".cite[data-key]"); if (a) { clearTimeout(peekT); peekHide = setTimeout(hidePeek, 300); } });
function hidePeek() { $("peek").style.display = "none"; peekFor = null; }
function showPeek(a) {
  const key = a.dataset.key, run = S.runs[a.dataset.rid] || {}, src = (run.sources || []).find(s => s.key === key) || {};
  const pages = (src.pages || []).map(String), page = a.dataset.page || pages[0] || "1";
  const id = key + "/" + page; if (peekFor === id && $("peek").style.display === "block") return; peekFor = id;
  const snip = (src.snippets || []).find(n => String(n.page) === page) || null;
  const pk = $("peek");
  pk.innerHTML = `<div class="ph"><span dir="auto"><b>${esc(src.authors || key)}${src.year ? " (" + esc(src.year) + ")" : ""}</b> · p. ${esc(page)}</span><a id="peekOpen">Open in Zotero</a></div>
    <div class="img"><span class="muted">Loading page…</span></div>${snip ? `<div class="snip" dir="auto">“${esc(snip.text.slice(0, 220))}${snip.text.length > 220 ? "…" : ""}”</div>` : ""}`;
  const r = a.getBoundingClientRect(), w = Math.min(380, innerWidth * 0.9);
  pk.style.left = Math.max(8, Math.min(r.left, innerWidth - w - 8)) + "px";
  const below = r.bottom + 8;
  pk.style.top = (innerHeight - below > 360 ? below : Math.max(8, r.top - Math.min(innerHeight * 0.75, 560) - 8)) + "px";
  pk.style.display = "block";
  const img = new Image();
  img.onload = () => { if (peekFor === id) pk.querySelector(".img").replaceChildren(img); };
  img.onerror = () => { if (peekFor === id) pk.querySelector(".img").innerHTML = `<span class="muted" style="padding:14px;text-align:center">No PDF page to show: no PDF on this Mac, or the claim rests on the abstract or metadata.</span>`; };
  img.src = `/api/items/${key}/page/${encodeURIComponent(page)}.png?t=${encodeURIComponent(TOKEN || "")}`;
  $("peekOpen").onclick = async () => { try { const d = await api(`/api/items/${key}/pdf`, {quiet: true}); location.href = d.attachment ? `zotero://open-pdf/library/items/${d.attachment}?page=${page}` : `zotero://select/library/items/${key}`; } catch (e) { location.href = `zotero://select/library/items/${key}`; } };
}

/* =====================================================================
   start
   ===================================================================== */
(async () => {
  clog("app.load", {ua: navigator.userAgent});
  registerCommands(); iconize();
  try { S.prefs = await api("/api/ui", {quiet: true}); } catch (e) { S.prefs = {}; }
  S.prefs.hotkeys = S.prefs.hotkeys || {};
  S.prefs.layout = {...defaultLayout(), ...(S.prefs.layout || {})};
  S.prefs.notices_mode = S.prefs.notices_mode || "minimal";
  applyLayout();
  setupResizers(); paintKeys();
  try { const a = await api("/api/appearance", {quiet: true}); applyAccent(a.accent); applyNotices(a.notices); applyFont(a.font, a.font_size, a.response_font, a.transcript_width); applyTheme(a.theme); applyCiteColor(a.cite_color);
    S.iconColor = a.icon_color; S.iconFont = a.icon_font; renderIconChoices(); $("voiceSearches").value = a.voice_searches || 40; } catch (e) { applyAccent(S.accent); applyNotices("top-right"); }
  await status(); await Promise.all([loadVoices(), loadContexts(), loadPrompts()]); await loadConvs();
  newConv(); inspTab("env"); renderLeft(); loadUsage(); setInterval(() => loadUsage(), 300000);
  // The native Mac app shows Settings and Feedback from here: ?embed=settings[&tab=hotkeys] or ?embed=feedback
  const embed = new URLSearchParams(location.search).get("embed");
  if (embed) {
    const P = new URLSearchParams(location.search), id = P.get("id");
    document.body.classList.add("embed");
    const typing = () => { const a = document.activeElement; return !!a && (a.matches("input:not([type=radio]):not([type=checkbox]), textarea, select, [contenteditable=true]")); };
    addEventListener("focusin", () => { try { window.webkit.messageHandlers.ibid.postMessage(typing() ? "typing" : "idle"); } catch (x) {} });
    addEventListener("focusout", () => setTimeout(() => { try { window.webkit.messageHandlers.ibid.postMessage(typing() ? "typing" : "idle"); } catch (x) {} }, 0));
    // Esc, with nothing open on the page, takes the Mac app back to your conversations.
    addEventListener("keydown", e => { if (e.key === "Escape" && !S.modals.length && !e.defaultPrevented) { try { window.webkit.messageHandlers.ibid.postMessage("close"); } catch (x) {} } });
    S.embedKind = embed;
    if (embed === "settings") { leftTab("settings"); if (P.get("tab")) showSettings(P.get("tab")); }
    else if (embed === "feedback") { leftTab("feedback"); if (P.get("new")) openFeedback(); }
    else if (embed === "voice" && id) openVoice(id);
    else if (embed === "context" && id) openCtxView(id);
    else if (embed === "newvoice") openVoiceSheet();
    else if (embed === "newcontext") openWsSheet();
    S.embedReady = true;   // from here on, falling back to the chat means "go back" in the Mac app
    requestAnimationFrame(() => document.body.classList.add("ready"));
  }
  setInterval(status, 20000);
  setInterval(() => { if (!S.busy && S.screen === "chat" && !S.modals.length) { loadConvs(); loadContexts(); if (S.conv) loadMemory(); } }, 60000);
})();
