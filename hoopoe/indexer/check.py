"""Setting up and checking the index: `hoopoe index setup | test | status | config | log`, and removing the old
tool's own scheduled job (Hoopoe's Repeat replaces it)."""
from __future__ import annotations

import os
import shutil
import subprocess
import time
import urllib.request
from pathlib import Path

from . import HOME, ZMCP_CONF, pretty, prog, zmcp
from .conf import apply_coverage, apply_zmcp, load, save, show


class Tally:
    def __init__(self):
        self.passed = self.failed = 0

    def ok(self, m):
        print(f"  ✓ {m}")
        self.passed += 1

    def bad(self, m, fix=""):
        print(f"  ✗ {m}" + (f"\n      fix: {fix}" if fix else ""))
        self.failed += 1

    def warn(self, m):
        print(f"  ! {m}")


# 0.18 changed how passages are labelled (no parent_item_key or has_fulltext): Hoopoe's text-quality, misread and
# "gave no text" steps would find nothing. Pinned until Hoopoe reads the new labels.
ZMCP_SPEC = "zotero-mcp-server[semantic,pdf]<0.18"


def _uid() -> int:
    return os.getuid()


_USER = __import__("getpass").getuser()
OLD_LABELS = [f"com.{_USER}.corpus-query", f"com.{_USER}.zotero-mcp-update"]


def job_remove() -> int:
    """The old tool's own launchd jobs, removed (Hoopoe's Repeat runs updates now)."""
    for label in OLD_LABELS:
        subprocess.run(["launchctl", "bootout", f"gui/{_uid()}/{label}"], capture_output=True)
        (HOME / f"Library/LaunchAgents/{label}.plist").unlink(missing_ok=True)
    print("The old scheduled job is removed (the Corpus → Repeat schedules updates now).")
    return 0


def _pdf_count(root: Path) -> tuple[int, int]:
    n = placeholders = 0
    for d, dirs, files in os.walk(root):
        dirs[:] = [x for x in dirs if not x.startswith(".")]
        for f in files:
            if f.lower().endswith(".pdf"):
                n += 1
        placeholders += sum(1 for f in files if f.startswith(".") and f.endswith(".icloud"))
    return n, placeholders


def test() -> int:
    c, t = load(), Tally()
    tess = c.get("OCR_ENGINE", "apple") == "tesseract"
    tools = ["zotero-cli", "ollama"] + ((["pdftotext", "pdfinfo"] + (["ocrmypdf", "tesseract"] if tess else [])) if c["OCR_ENABLED"] == "yes" else [])
    print("Tools")
    if shutil.which("zotero-mcp") or _importable("zotero_mcp"):
        t.ok("zotero-mcp")
    else:
        t.bad("zotero-mcp missing", f"{prog()} index setup")
    for tool in tools:
        (t.ok(tool) if shutil.which(tool) else t.bad(f"{tool} missing", f"{prog()} index setup"))
    if c["OCR_ENABLED"] == "yes" and not tess:
        import importlib.util
        (t.ok("OCR: Apple's (Vision)") if importlib.util.find_spec("ocrmypdf_appleocr") else t.bad("OCR: Apple's isn't installed", "hoopoe update"))
    if c["OCR_ENABLED"] == "yes" and tess and shutil.which("tesseract"):
        langs = set(subprocess.run(["tesseract", "--list-langs"], capture_output=True, text=True).stdout.split())
        for lang in c["OCR_LANGS"].split("+"):
            (t.ok(f"OCR language {lang}") if lang in langs else t.bad(f"OCR language {lang} missing", "brew install tesseract-lang"))
    print("Ollama")
    try:
        body = f'{{"model":"{c["EMBED_MODEL"]}","input":"test"}}'.encode()
        with urllib.request.urlopen(urllib.request.Request("http://localhost:11434/api/embed", body), timeout=60) as r:
            ("embeddings" in r.read().decode()) and t.ok(f"{c['EMBED_MODEL']} responds")
    except Exception:
        t.bad(f"{c['EMBED_MODEL']} not responding", f"brew services start ollama; ollama pull {c['EMBED_MODEL']}")
    print("Zotero")
    try:
        with urllib.request.urlopen("http://localhost:23119/api/users/0/items?limit=1", timeout=5) as r:
            t.ok("local API on") if r.status == 200 else t.bad(f"local API not reachable (HTTP {r.status})")
    except Exception as e:
        t.bad(f"local API not reachable ({e})", "open Zotero; Settings → Advanced → Allow other applications…")
    root = Path(c["PDF_DIR"])
    if root.is_dir():
        n, ph = _pdf_count(root)
        t.ok(f"PDF_DIR has {n} PDFs") if n else t.bad(f"no PDFs in {root}", f"{prog()} index set PDF_DIR /correct/folder")
        t.ok("no iCloud placeholders") if not ph else t.bad(f"{ph} PDFs not downloaded", f"Finder: right-click {root} → Keep Downloaded")
    else:
        t.bad(f"PDF_DIR not found: {root}", f"{prog()} index set PDF_DIR /correct/folder")
    print("Index")
    try:
        import json
        s = json.loads(ZMCP_CONF.read_text())["semantic_search"]
        good = s.get("embedding_model") == "ollama" and s["embedding_config"]["model_name"] == c["EMBED_MODEL"] and s["chunking"]["enabled"]
    except Exception:
        good = False
    t.ok(f"zotero-mcp config valid (ollama, {c['EMBED_MODEL']}, chunking on)") if good else \
        t.bad("zotero-mcp config missing, invalid or not matching settings", f"{prog()} index setup")
    try:
        count = int(zmcp.db_status().get("Document count", "0").replace(",", ""))
    except ValueError:
        count = 0
    if count > 0:
        t.ok(f"index has {count} passages")
        r = subprocess.run([shutil.which("zotero-cli") or "zotero-cli", "search", "--mode", "semantic", "test", "--limit", "1"], capture_output=True)
        t.ok("semantic search works") if r.returncode == 0 else t.bad("semantic search failed", "zotero-cli search --mode semantic test  (shows the error)")
    else:
        t.bad("index empty or unreadable", f"{prog()} index rebuild")
    for label in OLD_LABELS:
        if subprocess.run(["launchctl", "print", f"gui/{_uid()}/{label}"], capture_output=True).returncode == 0:
            t.bad(f"the old tool's scheduled job {label} is still loaded", f"{prog()} index job remove")
    lock = Path(c["STATE_DIR"]) / "lock"
    if lock.is_file():
        try:
            os.kill(int(lock.read_text().strip()), 0)
        except (ValueError, OSError):
            t.warn("stale OCR lock (cleared automatically on next run)")
    print(f"\n{t.passed} passed, {t.failed} failed.")
    return 0 if t.failed == 0 else 1


def _importable(mod: str) -> bool:
    try:
        __import__(mod)
        return True
    except ImportError:
        return False


def status() -> int:
    c = load()
    print("Running:")
    out = subprocess.run(["pgrep", "-fl", "hoopoe.indexer index (update|scheduled)|update-db|ocrmypdf"], capture_output=True, text=True).stdout
    lines = [x for x in out.splitlines() if not x.startswith(f"{os.getpid()} ")]
    print("\n".join("  " + x for x in lines) if lines else "  nothing")
    st = Path(c["STATE_DIR"])
    print(f"OCR ({c['OCR_ENABLED']}) progress, {st}:")
    for n in ("done", "failed", "hastext"):
        p = st / f"{n}.txt"
        print(f"  {n:<8} {sum(1 for _ in open(p, encoding='utf-8', errors='replace')) if p.exists() else 0}")
    print("Index:")
    s = zmcp.db_status()
    keep = [f"{k}: {v}" for k, v in s.items() if any(w in k for w in ("Document count", "Embedding model", "Last update", "Passage chunking"))]
    print("\n".join("  " + x for x in keep) if keep else f"  not readable (run: {prog()} index test)")
    log = Path(c["LOG_FILE"])
    print(f"Last log lines ({log}):")
    if log.exists():
        for x in log.read_text(errors="replace").splitlines()[-8:]:
            print("  " + x)
    else:
        print("  no log yet")
    return 0


def log(follow: bool = False) -> int:
    p = Path(load()["LOG_FILE"])
    if not p.exists():
        print("No log yet.")
        return 0
    if follow:
        print(f"Following {p}. New lines appear as they're written; Ctrl-C to stop.")
        return subprocess.call(["tail", "-n", "20", "-f", str(p)])
    print("\n".join(p.read_text(errors="replace").splitlines()[-40:]))
    return 0


def config() -> int:
    print(show(load()))
    return 0


# ---------- setup ----------

def _ask(c: dict, key: str, question: str = "") -> None:
    q = question or key
    if os.environ.get("HOOPOE_ASSUME_YES") == "1":
        return
    ans = input(f"{q} [{pretty(c[key])}]: ").strip()
    if ans:
        c[key] = os.path.expanduser(ans)


def _confirm(q: str, default: bool = True) -> bool:
    if os.environ.get("HOOPOE_ASSUME_YES") == "1":
        return default
    ans = input(f"{q} [{'Y/n' if default else 'y/N'}]: ").strip().lower()
    return default if not ans else ans in ("y", "yes")


def _choose(c: dict, key: str, q: str, options: list[tuple[str, str]]) -> None:
    print(q)
    for i, (_v, label) in enumerate(options, 1):
        print(f"  {i}) {label}")
    values = [v for v, _ in options]
    default = values.index(c[key]) + 1 if c[key] in values else (values.index("*") + 1 if "*" in values and c[key] else 1)
    while True:
        ans = "" if os.environ.get("HOOPOE_ASSUME_YES") == "1" else input(f"Choice [{default}]: ").strip()
        n = int(ans) if ans.isdigit() else (default if not ans else 0)
        if 1 <= n <= len(options):
            break
        print(f"  Enter a number from 1 to {len(options)}.")
    if values[n - 1] == "*":
        _ask(c, key, "  Enter value")
    else:
        c[key] = values[n - 1]


def setup() -> int:
    """The index's first setup: tools, library folder, embedding model, coverage, OCR, zotero-mcp's config, the
    model in Ollama, and a first build if there's no index yet. Enter keeps the value in brackets."""
    c = load()
    print("== Hoopoe: index setup ==\nEnter keeps the value in brackets. Optional steps can be skipped.")
    print("\n--- Tools")
    if not shutil.which("brew"):
        print("Homebrew is required: https://brew.sh")
        return 1
    missing = [x for x in ("ollama", "ocrmypdf", "pdftotext", "tesseract") if not shutil.which(x)]
    if missing:
        print("Missing: " + " ".join(missing))
        if _confirm("Install them with Homebrew (ollama, ocrmypdf, tesseract-lang, poppler)?"):
            subprocess.call(["brew", "install", "ollama", "ocrmypdf", "tesseract-lang", "poppler"])
    else:
        print("Homebrew tools present.")
    if shutil.which("zotero-mcp"):
        print("zotero-mcp present.")
    elif _confirm("Install zotero-mcp?"):
        if not shutil.which("uv") and _confirm("Install uv (needed for zotero-mcp)?"):
            subprocess.call(["sh", "-c", "curl -LsSf https://astral.sh/uv/install.sh | sh"])
        subprocess.call(["uv", "tool", "install", ZMCP_SPEC])
    print("\n--- Library")
    _ask(c, "PDF_DIR", "Folder holding the Zotero PDFs")
    if not Path(c["PDF_DIR"]).is_dir():
        print(f"Warning: folder does not exist: {c['PDF_DIR']}")
    print("\n--- Embedding model")
    _choose(c, "EMBED_MODEL", "Which model turns passages into vectors?", [
        ("bge-m3", "bge-m3: multilingual (100+ languages), larger, slower (recommended)"),
        ("nomic-embed-text", "nomic-embed-text: English-oriented, smaller, faster"),
        ("*", "Another Ollama embedding model")])
    print("\n--- Coverage")
    _choose(c, "COVERAGE", "How much of each document should be searchable?", [
        ("whole", "Whole documents, up to 2,000 pages (books included; large index, slow first build)"),
        ("first20", "Roughly the first 20 pages of each item (small index, fast build)"),
        ("custom", "Custom limits")])
    apply_coverage(c)
    if c["COVERAGE"] == "custom":
        _ask(c, "PDF_MAX_PAGES", "Max pages extracted per PDF")
        _ask(c, "MAX_CHUNKS", "Max passages indexed per item")
    print("\n--- OCR (optional)\nScanned PDFs have no text layer, so they are searchable only by title and metadata.")
    if _confirm("OCR scanned PDFs before indexing?", c["OCR_ENABLED"] == "yes"):
        c["OCR_ENABLED"] = "yes"
        _choose(c, "OCR_LANGS", "OCR languages:", [("eng", "English"), ("eng+fra", "English + French"),
                                                   ("eng+deu", "English + German"), ("eng+spa", "English + Spanish"),
                                                   ("*", "Other (Tesseract codes joined by +, e.g. eng+fra+fas)")])
        if _confirm("Keep a copy of each original PDF before OCR changes it?", c["BACKUP_ENABLED"] == "yes"):
            c["BACKUP_ENABLED"] = "yes"
            _ask(c, "BACKUP_DIR", "Where originals are copied before OCR")
        else:
            c["BACKUP_ENABLED"] = "no"
    else:
        c["OCR_ENABLED"] = "no"
    save(c)
    print(f"\nSaved {pretty(conf_path())}")
    print("\n--- Ollama")
    subprocess.run(["brew", "services", "start", "ollama"], capture_output=True)
    for _ in range(10):
        try:
            urllib.request.urlopen("http://localhost:11434/api/tags", timeout=2)
            break
        except Exception:
            time.sleep(2)
    listed = subprocess.run(["ollama", "list"], capture_output=True, text=True).stdout if shutil.which("ollama") else ""
    if any(line.startswith(c["EMBED_MODEL"]) for line in listed.splitlines()):
        print(f"{c['EMBED_MODEL']} already pulled.")
    elif _confirm(f"Download {c['EMBED_MODEL']} now?"):
        subprocess.call(["ollama", "pull", c["EMBED_MODEL"]])
    print("\n--- zotero-mcp config")
    if _confirm(f"Write these settings into {pretty(ZMCP_CONF)}?"):
        try:
            r = apply_zmcp(c)
        except RuntimeError as e:
            print(e)
            return 1
        print("Written.")
        if r == "CHANGED":
            print(f"Index settings changed. Existing passages keep the old settings until: {prog()} index rebuild")
    job_remove()
    print("\n--- Index")
    try:
        count = int(zmcp.db_status().get("Document count", "0").replace(",", ""))
    except ValueError:
        count = 0
    if count > 0:
        print(f"Index exists ({count} passages).")
    elif _confirm("No index yet. Building it takes hours to days. Build it now?", False):
        from . import update
        update.rebuild(confirmed=True)
    else:
        print(f"Later: {prog()} index rebuild, or Update in Hoopoe's Corpus.")
    if _confirm("Run the index tests now?"):
        test()
    return 0


def conf_path() -> Path:
    from .conf import path
    return path()

