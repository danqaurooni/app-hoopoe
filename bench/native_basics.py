"""The basics check: the rules every screen of Hoopoe keeps, read from the Mac app's source (the screens only run on a Mac).
Runs anywhere, before each release.

    python bench/native_basics.py

It fails on:
  1. a popover whose content has no closesOnEsc, or a sheet with nothing on Esc (escCloses)
  2. a Settings page that doesn't show its sections as tabs (SettingsPage)
  3. a setting that Settings' search can't find (SettingsIndex in Models.swift)
  4. a setting that depends on a switch but isn't greyed with it (.disabled)
  5. a note under a setting longer than 8 words, or one that repeats its name
  6. a notice longer than 9 words, or ending with a full stop
  7. wording: "0 failed", or a count followed by a plural without a check for one
  8. what opens as a window, a sheet or a page with something to fill in, without putting the cursor in it (0.44.77)
  9. the main window's keys not switched off while a sheet is up (0.44.77)
 10. an empty state longer than one short line (8 words)
 11. a button that is only an icon, without a name (.help or .accessibilityLabel)
 12. a path shown any way but PathText or Say.path (which end in … and say it whole on hover)
 13. a web page in the app: every screen is the Mac's own (0.44.78)
 14. ⌫ asked for as .delete alone: Keys.backspace, which knows both characters the Mac sends for it (0.44.79)
 15. a list that finds nothing and says so any way but "No matches" (0.44.79)
 16. a menu's item that isn't in title case: "… This Conversation" (0.44.79)
 17. a variable that is set but never read (0.44.79)
 18. a server route neither the app nor the bench calls (0.44.79)
 19. an error shown raw: AppModel.said(error) (0.44.79)
 20. a color that stays blue whatever the accent, or a window of its own that doesn't get the accent (0.44.82)
How a screen looks, whether it jumps, and what Esc and Tab really do are for the Mac screens job on GitHub
(bench/mac_screens.sh; Actions → Mac screens), run before a release that changes a screen.
"""
import re
import sys
from pathlib import Path

SRC = Path(__file__).resolve().parents[1] / "mac/Sources/Hoopoe"
FILES = {p.name: p.read_text() for p in sorted(SRC.glob("*.swift"))}
INDEX = set(re.findall(r'\("([^"]+)", "[^"]*"\)', FILES["Models.swift"]))
PAGES = {"Appearance": ("SettingsPages.swift", "AppearancePane"), "Corpus": ("SettingsPages.swift", "CorpusPane"),
         "Sound": ("Sounds.swift", "SoundPane"), "Hotkeys": ("Hotkeys.swift", "HotkeysPane")}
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
        if not re.search(r"cancelAction|closesOnEsc|onExitCommand|escCloses", body + inner):
            fail(f"{f}:{line_of(t, m.start())}", 1, "a sheet with nothing on Esc (.escCloses { … })")

for page, (file, name) in PAGES.items():
    v = view(file, name)
    if not v:
        fail(page, 0, f"{name} not found in {file}")
        continue
    # 2: tabs
    if not re.search(r"Settings(Tabs|Page)\(", v):
        fail(page, 2, "its sections aren't tabs (SettingsTabs)")
    # 3: every setting findable
    for lab in re.findall(r'(?:SettingRow|tagged|menu|Toggle|LabeledContent|Picker|Slider)\("([^"]+)"', v):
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
    # 4 again: a row under a switch (sub: true) is greyed with it, by itself or with the rows around it
    for m in re.finditer(r"SettingRow\([^\n]*sub: true\)", v):
        around = [block(v, g.start()) for g in re.finditer(r"Group \{", v)]
        held = any(m.group(0) in b and ".disabled(" in v[v.index(b) + len(b):v.index(b) + len(b) + 60] for b in around)
        body = block(v, m.end())
        after = v[v.index(body, m.end()) + len(body):][:120]
        if not held and not re.match(r"\s*\.disabled\(", after):
            fail(page, 4, f"a row under a switch isn't greyed with it: {m.group(0)[:60]}")

# 5: short notes, on every page with settings
for f, t in FILES.items():
    for m in re.finditer(r'(?:SettingRow|tagged)\("([^"]+)", note: (?:[^"\n]*? \? )?"([^"]+)"', t):
        name, note = m.groups()
        if len(note.split()) > 8 and "debug-bridge.token" not in note:
            fail(f"{f}:{line_of(t, m.start())}", 5, f"a note of {len(note.split())} words: “{note[:60]}…”")
        if note.lower() == name.lower():
            fail(f"{f}:{line_of(t, m.start())}", 5, f"“{name}”: its note repeats it")

# 6: notices: one short line, no full stop (what's in a \\(…) counts as one word)
for f, t in FILES.items():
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
OPENS = ("SignInSheet", "PaletteView", "TextQuestionView", "AllConversationsPage", "FindBar", "MentionMenu", "ScopeMenu", "CommentDraftCard", "SettingsWindow",
         "NewConversationSheet")
for name in OPENS:
    f = next((f for f in FILES if re.search(rf"struct {name}\b", FILES[f])), None)
    v = view(f, name) if f else ""
    if "TextField(" not in v:
        fail(name, 8, "no longer has a text field: take it off the list")
    elif ".focused(" not in v or not re.search(r"\w*[fF]ocused = true|focus = \"", v):
        fail(name, 8, "opens without the cursor in its field (.focused, set in onAppear)")
for f, t in FILES.items():      # a new sheet or window with a field has to be on the list
    for m in re.finditer(r"(?:\.sheet\(|Panels\.shared\.show\()", t):
        for v in re.findall(r"\b([A-Z]\w+)\(", trailing(t, m.end())):
            home = next((g for g in FILES if re.search(rf"struct {v}\b", FILES[g])), None)
            if home and "TextField(" in view(home, v) and v not in OPENS:
                fail(f"{f}:{line_of(t, m.start())}", 8, f"{v} has a text field: put the cursor in it, and add it to the list here")
if "takesKeyboard: true" not in view("HelpPages.swift", "FeedbackWindow"):
    fail("FeedbackWindow", 8, "a new report opens without the cursor in it")
if "takesKeyboard: true" not in view("CorpusPages.swift", "RepeatEditor"):
    fail("RepeatEditor", 8, "a popover that leaves the keyboard to the window behind it")
# 9: the keyboard belongs to the window in front
app = FILES["HoopoeApp.swift"]
if not re.search(r"let onSheet = .*sheetParent", app) or not re.search(r"let sheetOpen = onSheet \|\|", app):
    fail("HoopoeApp.swift", 9, "a sheet in front doesn't stop the main window's keys (sheetOpen)")
for f, t in FILES.items():
    # 10: empty states
    for m in re.finditer(r'"((?:No|Nothing) [^"\\]*)"', t):
        if len(m.group(1).split()) > 8:
            fail(f"{f}:{line_of(t, m.start())}", 10, f"an empty state of {len(m.group(1).split())} words: “{m.group(1)[:60]}…”")
    # 11: icons have names
    for m in re.finditer(r"label: \{\s*Image\(systemName:", t):
        b = block(t, m.start())
        after = t[t.index(b, m.start()) + len(b):][:260]
        if not re.search(r"\.help\(|\.accessibilityLabel\(", b + after):
            fail(f"{f}:{line_of(t, m.start())}", 11, "a button that is only an icon, without a name (.help)")
    # 12: paths
    for m in re.finditer(r"Text\((?:\w+\.)*(?:path|folder|dir)\)", t):
        if f != "Fields.swift":
            fail(f"{f}:{line_of(t, m.start())}", 12, f"a path shown raw: {m.group(0)} (use PathText)")
    # 13: no web pages
    if "WKWebView" in t or "import WebKit" in t:
        fail(f, 13, "a web page: every screen is the Mac's own")

    # 14, 15, 16, 19
    for m in re.finditer(r"onKeyPress\((?:keys: )?\[?\.delete\b", t):
        fail(f"{f}:{line_of(t, m.start())}", 14, "⌫ by .delete alone (use Keys.backspace)")
    for m in re.finditer(r'"(No match|Nothing matches[^"\n]*|No items match[^"\n]*|Nothing has every[^"\n]*)"', t):
        fail(f"{f}:{line_of(t, m.start())}", 15, f"“{m.group(1)[:40]}”: say “No matches”")
    for m in re.finditer(r'(?:PalAction\(label: |\bButton\()[^\n{]*"[^"\n]*(?:this conversation)[^"\n]*"', t):
        fail(f"{f}:{line_of(t, m.start())}", 16, f"not in title case: {m.group(0)[:70]}")
    for m in re.finditer(r'"\\\(error\)"', t):
        fail(f"{f}:{line_of(t, m.start())}", 19, "an error shown raw (use AppModel.said(error))")

    # 20: blue whatever the accent (the system's link and accent colors; Theme.swift's Accent is where they end)
    for m in re.finditer(r"buttonStyle\(\.link\)|toggleStyle\(\.checkbox\)|Color\.accentColor|: Color = \.accentColor|\.controlAccentColor|\.linkColor|(?<![\w])\.blue\b|systemBlue", t):
        if not (f == "Theme.swift" and m.group(0) == ".controlAccentColor"):
            fail(f"{f}:{line_of(t, m.start())}", 20, f"{m.group(0)}: always blue (use .tint, WordsStyle or Accent.now)")
    if re.search(r"NS(?:Hosting(?:View|Controller))\(rootView", t) and f != "Hoopoe.swift" and not re.search(r"\.tint\(|Tinted\(\)", t):
        fail(f, 20, "a window or popover of its own without the accent (.tint)")

# 17: set, never read
CODE = re.sub(r"(?m)(?:^|\s)//.*$", "", "\n".join(FILES.values()))
THEIRS = {"acceptsFirstResponder", "canBecomeKeyView", "errorDescription", "readablePasteboardTypes"}      # AppKit reads these
for n in sorted(set(re.findall(r"\bvar (\w+)\b", CODE)) - THEIRS):
    for m in re.finditer(rf"\b{n}\b", CODE):
        before, after = CODE[max(0, m.start() - 12):m.start()], CODE[m.end():m.end() + 14]
        if re.search(r"\? $", before) or not (re.search(r"\b(?:var|let|case|func)\s+$", before) or re.match(r"\s*(?::|[+-]?=(?!=))", after)):
            break
    else:
        fail(n, 17, "set, never read")

# 18: routes nobody calls (the parts of a path given by the app are \\(…) there and {…} in the bench)
ROOT = Path(__file__).resolve().parents[1]
CALLS = "\n".join([*FILES.values(), *(p.read_text() for p in (ROOT / "bench").glob("*.py") if p.name not in ("undo.py", "fakes.py"))])
for method, path in re.findall(r'@app\.(get|post|put|patch|delete)\("(/api/[^"]+)"', (ROOT / "hoopoe/server.py").read_text()):
    rx = r"[^\s\"?]+".join(re.escape(x) for x in re.split(r"\{\w+\}", path)) + r"(?![\w/-])"
    if not re.search(rx, CALLS):
        fail(f"{method.upper()} {path}", 18, "nothing calls it")

print("\n".join(fails) if fails else "The screens keep the basics (as far as their source shows).")
print(f"{len(fails)} failure(s).")
sys.exit(1 if fails else 0)
