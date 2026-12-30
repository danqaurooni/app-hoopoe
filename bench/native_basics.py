"""The basics check for the Mac app's own (SwiftUI) screens, read from their source: they only run on a Mac, so this
checks the code for the same rules bench/basics.py tests in the web pages. Runs anywhere, before each release.

    python bench/native_basics.py

It fails on:
  1. a popover whose content has no closesOnEsc, or a sheet with no button on Esc (.keyboardShortcut(.cancelAction))
  2. a Settings page that doesn't show its sections as tabs (SettingsTabs)
  3. a setting on a native Settings page that Settings' search can't find (SettingsIndex in Models.swift)
  4. a control on a Settings page that depends on a switch but isn't greyed with it (.disabled)
  5. a description under a setting longer than 8 words (a caption Text on a Settings page)
  6. a notice longer than 9 words, or ending with a full stop
  7. wording: "0 failed", or a count followed by a plural without a check for one
  8. a view with a text field that opens as a window, a sheet or a page, without putting the cursor in it (0.44.77)
  9. the main window's keys not switched off while a sheet is up, or a web page's window not given the keyboard (0.44.77)
What it can't see (how a screen looks, whether it jumps, what Esc really does on screen) is for the Mac screens job
on GitHub (Actions → Mac screens), run when asked.
"""
import re
import sys
from pathlib import Path

SRC = Path(__file__).resolve().parents[1] / "mac/Sources/Hoopoe"
FILES = {p.name: p.read_text() for p in sorted(SRC.glob("*.swift"))}
INDEX = set(re.findall(r'\("([^"]+)", "[^"]*"\)', FILES["Models.swift"]))
# the native Settings pages: their file and their view (Appearance and Corpus are web pages: bench/basics.py)
PAGES = {"Sound": ("Sounds.swift", "SoundPane"), "Hotkeys": ("Hotkeys.swift", "HotkeysPane")}
fails = []


def fail(where, rule, what):
    fails.append(f"{where}: [{rule}] {what}")


def block(text, start):
    """The text of the brace block that opens at or after `start`."""
    i = text.index("{", start)
    depth = 0
    for j in range(i, len(text)):
        depth += {"{": 1, "}": -1}.get(text[j], 0)
        if depth == 0:
            return text[i:j + 1]
    return text[i:]


def trailing(text, start):
    """The trailing closure of a call that opens at `start` (just after its "("): past the matching ")", the next block."""
    depth = 1
    for j in range(start, len(text)):
        depth += {"(": 1, ")": -1}.get(text[j], 0)
        if depth == 0:
            return block(text, j)
    return ""


def view(file, name):
    t = FILES[file]
    m = re.search(rf"struct {name}\b[^{{]*", t)
    return block(t, m.start()) if m else ""


def line_of(text, pos):
    return text.count("\n", 0, pos) + 1


# 1: popovers and sheets close on Esc
for f, t in FILES.items():
    for m in re.finditer(r"\.popover\(", t):
        body = trailing(t, m.end())
        if "closesOnEsc" not in body:
            # the content may be a view of its own: look inside it
            v = re.search(r"\{\s*([A-Z]\w+)\(", body)
            inner = view_text = ""
            if v:
                for ff in FILES:
                    view_text = view(ff, v.group(1))
                    if view_text:
                        break
            if "closesOnEsc" not in view_text:
                fail(f"{f}:{line_of(t, m.start())}", 1, "a popover Esc doesn't close (add .closesOnEsc { … })")
    for m in re.finditer(r"\.sheet\(", t):
        body = trailing(t, m.end())
        v = re.search(r"([A-Z]\w+)\(\)", body)
        inner = ""
        if v:
            for ff in FILES:
                inner = view(ff, v.group(1))
                if inner:
                    break
        if not re.search(r"cancelAction|closesOnEsc|onExitCommand", body + inner):
            fail(f"{f}:{line_of(t, m.start())}", 1, "a sheet with nothing on Esc (a Cancel button with .keyboardShortcut(.cancelAction))")

for page, (file, name) in PAGES.items():
    v = view(file, name)
    if not v:
        fail(page, 0, f"{name} not found in {file}")
        continue
    # 2: tabs
    if "SettingsTabs(" not in v:
        fail(page, 2, "its sections aren't tabs (SettingsTabs)")
    # 3: every setting findable
    for lab in re.findall(r'(?:Toggle|LabeledContent|Picker|Slider)\("([^"]+)"', v):
        if lab not in INDEX:
            fail(page, 3, f"“{lab}” isn't in Settings' search (SettingsIndex)")
    # 4: what follows a switch is greyed with it: a page with a master switch (`on`) greys every other control
    if re.search(r'Toggle\("[^"]+", isOn: \$on\)', v):
        rest = v.split("isOn: $on)", 1)[1]
        for m in re.finditer(r'\b(Toggle|LabeledContent|Section)\s*[({]', rest):
            # the control's statement: its call, its block if one follows, and the modifiers chained after it
            j = m.end() - 1
            if rest[j] == "(":
                depth = 0
                for k in range(j, len(rest)):
                    depth += {"(": 1, ")": -1}.get(rest[k], 0)
                    if depth == 0:
                        j = k + 1
                        break
            after = rest[j:]
            if after.lstrip(" ").startswith("{"):
                blk = block(rest, j)
                j = rest.index(blk, j) + len(blk)
            chain = re.match(r"(?:\s*\.[^\n]*)*", rest[j:]).group(0)
            inside = Section_greyed = False
            # a control inside a greyed Section is greyed with it
            for sm in re.finditer(r"Section\s*\{", rest[:m.start()]):
                sb = block(rest, sm.end() - 1)
                end = rest.index(sb, sm.start()) + len(sb)
                if end > m.start() and ".disabled(!on)" in rest[end:end + 40]:
                    inside = True
            if ".disabled(!on)" not in chain and not inside:
                fail(page, 4, f"a {m.group(1)} after the page's switch isn't greyed with it (.disabled(!on)): {rest[m.start():m.start() + 60].strip()!r}")
    # 5: short descriptions
    for m in re.finditer(r'Text\("([^"\\]+)"\)\s*\.font\(\.(?:caption|callout|footnote)\)', v):
        if len(m.group(1).split()) > 8:
            fail(page, 5, f"a description of {len(m.group(1).split())} words: “{m.group(1)[:60]}…”")

# 6: notices: one short line, no full stop (what's in a \\(…) counts as one word)
for f, t in list(FILES.items()) + [("app.js", (SRC.parents[2] / "hoopoe/static/app.js").read_text())]:
    for m in re.finditer(r'\b(?:notify|notice|errN|ok)\((?:[^"`\n]{0,60}\? )?(["`])((?:\\\([^\n]*?\)|(?!\1).)*)\1', t):
        s = re.sub(r"\\\((?:[^()]|\([^()]*\))*\)|\$\{[^}]*\}", "X", m.group(2))
        if len(s.split()) > 9 or (s.endswith(".") and not s.endswith("..")):
            fail(f"{f}:{line_of(t, m.start())}", 6, f"a notice too long, or with a full stop: “{s[:70]}”")

# 7: wording, in every string the app shows
for f, t in FILES.items():
    for m in re.finditer(r'"([^"\n]*)"', t):
        s = m.group(1)
        if re.search(r"\b0 failed\b", s):
            fail(f"{f}:{line_of(t, m.start())}", 7, f"“{s[:60]}”")
        if re.search(r"\\\((\w+)\) (items|notes|files|PDFs|passages|days|hours|minutes|conversations)\b", s):
            near = t[max(0, m.start() - 160):m.end() + 40]
            if not re.search(r"== 1|!= 1|plural|\^\[", near):
                fail(f"{f}:{line_of(t, m.start())}", 7, f"a count without a check for one: “{s[:60]}”")

# 8: what opens takes the keyboard. (Settings: its list, which the arrows move. The rest are fields inside a page already open.)
OPENS = ("SignInSheet", "PaletteView", "TextQuestionView", "AllConversationsPage", "FindBar", "MentionMenu", "ScopeMenu", "CommentDraftCard", "SettingsWindow")
for name in OPENS:
    f = next((f for f in FILES if re.search(rf"struct {name}\b", FILES[f])), None)
    v = view(f, name) if f else ""
    if "TextField(" not in v:
        fail(name, 8, "no longer has a text field: take it off the list")
    elif ".focused(" not in v or not re.search(r"\w*[fF]ocused = true", v):
        fail(name, 8, "opens without the cursor in its field (.focused, set in onAppear)")
for f, t in FILES.items():      # a new sheet or window with a field has to be on the list
    for m in re.finditer(r"(?:\.sheet\(|Panels\.shared\.show\()", t):
        for v in re.findall(r"\b([A-Z]\w+)\(", trailing(t, m.end())):
            home = next((g for g in FILES if re.search(rf"struct {v}\b", FILES[g])), None)
            if home and "TextField(" in view(home, v) and v not in OPENS:
                fail(f"{f}:{line_of(t, m.start())}", 8, f"{v} has a text field: put the cursor in it, and add it to the list here")
# 9: the keyboard belongs to the window in front
app, pane = FILES["HoopoeApp.swift"], FILES["WebPane.swift"]
if not re.search(r"let onSheet = .*sheetParent", app) or not re.search(r"let sheetOpen = onSheet \|\|", app):
    fail("HoopoeApp.swift", 9, "a sheet in front doesn't stop the main window's keys (sheetOpen)")
if "if WebPane.ownWindow(loaded) { WebPane.takeKeyboard(webView) }" not in pane or "tabFocusesLinks = true" not in pane:
    fail("WebPane.swift", 9, "a page that is a window isn't given the keyboard, or Tab skips its buttons")

print("\n".join(fails) if fails else "The native screens keep the basics (as far as their source shows).")
print(f"{len(fails)} failure(s).")
sys.exit(1 if fails else 0)
