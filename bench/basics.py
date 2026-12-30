"""The basics check: the rules every page of Hoopoe should keep, tested on the bench before a release.

    python bench/basics.py            (the bench running: bench/run.sh)

Each page of the web interface is opened as the Mac app opens it. A page fails on:
  1. a JavaScript error, or an error in the console
  2. a layout shift while it loads (something moving once it's drawn)
  3. a description under a setting's name longer than 8 words, or one that repeats the name
  4. a switch that, turned off, leaves what depends on it usable (it should grey out)
  5. a notice shown after a setting is changed
  6. a popover that Esc doesn't close
  7. a setting that Settings' search can't find (its name missing from SettingsIndex in mac/Sources/Hoopoe/Models.swift)
  8. wording: "1 PDFs"-style plurals, "0 failed", or folders joined with "|"
  9. an empty state longer than one short line (8 words)
 10. a visible control taken out of the keyboard's reach (tabindex="-1")
 11. a switch between choices that opens with none marked
 12. two elements with the same id (the second is never filled: New Scope came up empty, 0.44.59)
 13. a page's tabs, or its first line of settings, at another height than on the other pages of its kind
 14. text cut off with nothing to say so (a path stopped mid-word, 0.44.62)
 15. a window with something to fill in that opens with the cursor anywhere but in its first field (0.44.77)
 16. a window whose Tab leaves it, or misses one of its controls: Tab goes round inside, there and back (0.44.77)
Prints each failure; exits 1 if there are any.
"""
import json
import os
import re
import sys
from pathlib import Path
from playwright.sync_api import sync_playwright

BASE = f"http://127.0.0.1:{os.environ.get('BENCH_PORT', '8790')}"
TOKEN = os.environ.get("BENCH_TOKEN", "bench")
MEASURES = {}
ROOT = Path(__file__).resolve().parents[1]
PAGES = [
    ("Settings · Appearance", "settings&tab=appearance"), ("Settings · Corpus", "settings&tab=index&part=settings"),
    ("Corpus · Sources", "settings&tab=index&part=sources"), ("Corpus · Snapshots", "settings&tab=index&part=snapshots"),
    ("Corpus · Log", "settings&tab=index&part=log"), ("Activity Log", "log&panel=1"), ("Feedback Reports", "feedback&panel=1"),
    ("Configure · Principles", "configure&section=principles"), ("Configure · Skills", "configure&section=skills"),
    ("Configure · Scopes", "configure&section=contexts"), ("Configure · Voices", "configure&section=voices"),
    ("New Scope", "newcontext&panel=1"), ("New Conversation", "newconv&panel=1"), ("How Hoopoe Works", "howitworks&panel=1"),
    ("New Feedback", "feedback&new=1&panel=1"),
]
SHIFTS = """window.__shifts=[];new PerformanceObserver(l=>{for(const e of l.getEntries()) if(!e.hadRecentInput) window.__shifts.push({v:e.value,
  src:(e.sources||[]).map(s=>s.node&&s.node.nodeType===1?(s.node.tagName.toLowerCase()+(s.node.id?'#'+s.node.id:'')+(typeof s.node.className=='string'&&s.node.className?'.'+s.node.className.split(' ')[0]:'')):'text').join(', ')})}).observe({type:'layout-shift',buffered:true});"""
INDEX = set(re.findall(r'\("([^"]+)", "[^"]*"\)', (ROOT / "mac/Sources/Hoopoe/Models.swift").read_text()))
fails = []


def fail(page, rule, what):
    fails.append(f"{page}: [{rule}] {what}")


def visible_rows(pg):
    return pg.evaluate("""() => [...document.querySelectorAll('.srow')].filter(r => r.closest('.pane.on, .ipanel:not([hidden]), body') && r.offsetParent)
      .map(r => ({label: (r.querySelector('.sl b, .sl label')?.textContent || '').trim(), sub: (r.querySelector('.sl small')?.textContent || '').trim()}))""")


def check(pg, name, emb):
    errs = []
    pg.on("pageerror", lambda e: errs.append(str(e)))
    pg.on("console", lambda m: errs.append(m.text) if m.type == "error" and "favicon" not in m.text else None)
    pg.add_init_script(SHIFTS)
    pg.on("dialog", lambda d: d.dismiss())   # a confirm (a setting that needs a rebuild): answered No
    for attempt in (1, 2):   # the bench's server can be slow to answer while it loads a model: once more before failing
        try:
            pg.goto(f"{BASE}/?t={TOKEN}&app=bench&embed={emb}", timeout=60000)
            break
        except Exception:
            if attempt == 2:
                raise
    pg.wait_for_timeout(2500)
    for e in errs:
        fail(name, 1, e[:160])
    for s in pg.evaluate("window.__shifts"):
        if s["v"] > 0.002:
            fail(name, 2, f"layout shift {s['v']:.3f}: {s['src'][:120]}")
    # 14: what doesn't fit ends in …
    for t in pg.evaluate("""() => [...document.querySelectorAll('body *')].filter(e => {
          if (!e.offsetParent || e.scrollWidth <= e.clientWidth + 2) return false;
          const c = getComputedStyle(e), box = e.matches('input[readonly],textarea[readonly]');
          return (box || [...e.childNodes].some(n => n.nodeType === 3 && n.textContent.trim())) && (box || c.overflowX === 'hidden') && c.textOverflow !== 'ellipsis';
        }).map(e => (e.value || e.textContent).trim().slice(0, 50))"""):
        fail(name, 14, f"cut off: “{t}”")
    # 15 and 16: the pages that are a window of their own
    if "panel=1" in emb:
        at = "() => { const a = document.activeElement; return a && a !== document.body ? (a.id || a.textContent.trim().slice(0, 30) || a.tagName) : ''; }"
        first = pg.evaluate("() => { const e = [...document.querySelectorAll('input:not([type=checkbox]):not([type=radio]),textarea')].find(x => x.offsetParent && !x.disabled && !x.readOnly); return e ? e.id || e.tagName : null; }")
        now = pg.evaluate(at)
        if name.startswith("New ") and now != first:
            fail(name, 15, f"opens with the cursor in {now or 'nothing'}, not in {first}")
        for key in ("Tab", "Shift+Tab"):
            pg.keyboard.press("Tab")
            start, was = pg.evaluate(at), ""
            for _ in range(80):
                pg.keyboard.press(key); here = pg.evaluate(at)
                if here in ("", start):
                    break
                was = here
            if here != start or not start:
                fail(name, 16, f"{key} {'leaves the window' if not here else 'does not come back round'} after {was or start}")
    # 12: ids are one of a kind
    for d in pg.evaluate("() => { const n = {}; document.querySelectorAll('[id]').forEach(e => n[e.id] = (n[e.id] || 0) + 1); return Object.keys(n).filter(k => n[k] > 1); }"):
        fail(name, 12, f"two elements are #{d}")
    # 13: the same measures on every page of a kind
    if name.startswith("Settings"):
        m = pg.evaluate("() => ['.stabs', '.srows'].map(s => { const e = [...document.querySelectorAll(s)].find(x => x.offsetParent); return e ? Math.round(e.getBoundingClientRect().top) : null; })")
        MEASURES.setdefault("settings", (name, m))
        if MEASURES["settings"][1] != m:
            fail(name, 13, f"tabs and first row at {m}, on {MEASURES['settings'][0]} at {MEASURES['settings'][1]}")
    # 11: a switch between choices shows which is on
    for g in pg.evaluate("""() => [...document.querySelectorAll('[role=radiogroup]')].filter(g => g.offsetParent && g.querySelector('[role=radio]') && !g.querySelector('[role=radio][aria-checked=true]'))
      .map(g => g.getAttribute('aria-label') || g.className)"""):
        fail(name, 11, f"nothing marked as chosen in: {g}")
    # 3: descriptions, in every tab (tabs shown in turn)
    tabs = pg.locator(".stabs button:visible")
    rows = []
    for i in range(max(1, tabs.count())):
        if tabs.count():
            tabs.nth(i).click(); pg.wait_for_timeout(80)
        rows += visible_rows(pg)
    for r in rows:
        if r["sub"] and len(r["sub"].split()) > 8 and "debug-bridge.token" not in r["sub"]:
            fail(name, 3, f"“{r['label']}”: description of {len(r['sub'].split())} words")
        if r["sub"] and r["sub"].lower().rstrip(".") == r["label"].lower():
            fail(name, 3, f"“{r['label']}”: its description repeats it")
    # 7: every setting findable (the Settings pages only)
    if name.startswith("Settings"):
        for r in rows:
            if r["label"] and r["label"] not in INDEX:
                fail(name, 7, f"“{r['label']}” isn't in Settings' search (SettingsIndex)")
    # 4 and 5: each switch off, then back; what depends on it must be disabled; no notice may show
    if name.startswith("Settings") or name == "Corpus · Sources":
        n = pg.locator("input[data-yn]").count()
        for i in range(n):
            sw = pg.locator("input[data-yn]").nth(i)
            # its tab chosen, and its part of the Corpus shown (the parts not shown are hidden panels)
            sw.evaluate("""e => { const p = e.closest('.stab'), box = p?.parentElement; const ip = e.closest('.ipanel'); if (ip && ip.hidden) return;
              if (box?._pickTab) box._pickTab(box._panels.indexOf(p)); }"""); pg.wait_for_timeout(50)
            if not sw.is_visible() or sw.is_disabled():
                continue
            was = sw.is_checked()
            if not was:
                sw.check(); pg.wait_for_timeout(400)
            sw.uncheck(); pg.wait_for_timeout(500)
            bad = sw.evaluate("""s => { const out = [], label = s.closest('.srow')?.querySelector('.sl b, .sl label')?.textContent?.trim();
              // what depends on it is greyed once every switch it depends on is off (the token: any of the three tags)
              const dep = s.dataset.reveals && ![...document.querySelectorAll(`input[data-reveals="${s.dataset.reveals}"]`)].some(x => x.checked) && document.getElementById(s.dataset.reveals);
              if (dep) dep.querySelectorAll('input,select,textarea,button').forEach(c => { if (!c.disabled && c.offsetParent) out.push(label + ' → ' + (c.id || c.tagName)); });
              s.closest('.sc')?.querySelectorAll('input:not([data-yn]),select,textarea').forEach(c => { if (!c.disabled) out.push(label + ' → its box ' + (c.id || '')); });
              return out; }""")
            for b in bad:
                fail(name, 4, f"still usable with its switch off: {b}")
            if pg.locator(".notice:visible").count():
                fail(name, 5, f"a notice after a setting changed: {pg.locator('.notice:visible').first.inner_text()[:80]}")
                pg.evaluate("document.querySelectorAll('.notice').forEach(n => n.remove())")
            if was:
                sw.check(); pg.wait_for_timeout(400)
    # 6: popovers and menus close on Esc
    for opener, pop in (("#btnRepeat", "#repeatPop"),):
        if pg.locator(opener).is_visible():
            pg.click(opener); pg.wait_for_timeout(150)
            if pg.locator(pop).is_visible():
                pg.keyboard.press("Escape"); pg.wait_for_timeout(150)
                if pg.locator(pop).is_visible():
                    fail(name, 6, f"Esc doesn't close {pop}")
                    pg.keyboard.press("Escape")
    # 8: wording
    text = pg.evaluate("document.body.innerText")
    for m in re.finditer(r"(?<![\d.,])1 (PDFs|items|notes|files|passages|reports|conversations|works|sites|days|hours|minutes|sources|searches|pages|characters|websites|notebooks)\b|\b0 failed\b|\w\|/", text):
        fail(name, 8, f"wording: “{m.group(0)}”")
    # 9: empty states
    for t in pg.evaluate("[...document.querySelectorAll('.cfgempty, p.muted')].filter(e => e.offsetParent).map(e => e.textContent.trim())"):
        if len(t.split()) > 8:
            fail(name, 9, f"empty state of {len(t.split())} words: “{t[:70]}…”")
    # 10: controls out of the keyboard's reach
    for t in pg.evaluate("""[...document.querySelectorAll('button,input,select,textarea,a[href]')].filter(e => e.offsetParent && e.getAttribute('tabindex') === '-1' && !e.closest('[aria-hidden=true]'))
      .map(e => e.id || e.textContent.trim().slice(0, 30) || e.tagName)"""):
        fail(name, 10, f"out of the keyboard's reach: {t}")


with sync_playwright() as p:
    b = p.chromium.launch(executable_path=os.environ.get("CHROME", "/usr/bin/google-chrome"))
    for name, emb in PAGES:
        pg = b.new_page(viewport={"width": 760, "height": 900})
        try:
            check(pg, name, emb)
        except Exception as e:
            fail(name, 0, f"the check itself failed: {e}"[:200])
        pg.close()
    b.close()
print("\n".join(fails) if fails else "All pages keep the basics.")
print(f"{len(fails)} failure(s) on {len(PAGES)} pages.")
sys.exit(1 if fails else 0)
