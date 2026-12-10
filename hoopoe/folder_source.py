"""A folder as a source of a context: its text files and subfolders, read at answer time (not indexed).

Rules, as in the context editor: ("+", "subfolder"|"kind", value) takes in only those; ("−", …) leaves them out.
With no + rule, everything in the folder is in. A subfolder is a path relative to the folder ("drafts/"); a kind is a
file pattern ("*.md"). Text files are read as they are; PDFs through pdftotext, when it's installed."""
from __future__ import annotations

import fnmatch
import os
import re
import shutil
import subprocess
from pathlib import Path

TEXT = {".md", ".markdown", ".txt", ".tex", ".org", ".rst", ".html", ".htm", ".csv", ".json", ".yaml", ".yml", ".bib"}
KINDS = ["*.md", "*.txt", "*.tex", "*.pdf", "*.html", "*.org", "*.rst", "*.csv"]
MAX_FILES = 4000
_cache: dict = {}


def _sign(s: str) -> str:
    return "+" if s == "+" else "-"


def files(root: str, rules: list) -> list[str]:
    """The folder's files that the rules let in, as paths relative to it."""
    base = Path(os.path.expanduser(root or ""))
    if not base.is_dir():
        return []
    inc_dirs = [v.strip("/") for s, k, v in rules if _sign(s) == "+" and k == "subfolder"]
    exc_dirs = [v.strip("/") for s, k, v in rules if _sign(s) == "-" and k == "subfolder"]
    inc_kinds = [v for s, k, v in rules if _sign(s) == "+" and k == "kind"]
    exc_kinds = [v for s, k, v in rules if _sign(s) == "-" and k == "kind"]
    out = []
    for d, dirs, names in os.walk(base):
        dirs[:] = [x for x in dirs if not x.startswith(".")]
        rel_dir = os.path.relpath(d, base)
        rel_dir = "" if rel_dir == "." else rel_dir
        for n in names:
            if n.startswith("."):
                continue
            rel = f"{rel_dir}/{n}" if rel_dir else n
            ext = Path(n).suffix.lower()
            if ext not in TEXT and not (ext == ".pdf" and shutil.which("pdftotext")):
                continue
            under = lambda p: rel == p or rel.startswith(p + "/")   # noqa: E731
            if inc_dirs and not any(under(p) for p in inc_dirs):
                continue
            if any(under(p) for p in exc_dirs):
                continue
            if inc_kinds and not any(fnmatch.fnmatch(n.lower(), k.lower()) for k in inc_kinds):
                continue
            if any(fnmatch.fnmatch(n.lower(), k.lower()) for k in exc_kinds):
                continue
            out.append(rel)
            if len(out) >= MAX_FILES:
                return out
    return out


def text(root: str, rel: str) -> str:
    p = Path(os.path.expanduser(root)) / rel
    try:
        p = p.resolve()
        if not str(p).startswith(str(Path(os.path.expanduser(root)).resolve())):
            return ""   # stays inside the folder
        key = (str(p), p.stat().st_mtime)
    except OSError:
        return ""
    if key in _cache:
        return _cache[key]
    if p.suffix.lower() == ".pdf":
        try:
            t = subprocess.run(["pdftotext", "-layout", str(p), "-"], capture_output=True, text=True, timeout=60).stdout
        except (OSError, subprocess.SubprocessError):
            t = ""
    else:
        try:
            t = p.read_text(encoding="utf-8", errors="replace")
        except OSError:
            t = ""
    if len(_cache) > 500:
        _cache.clear()
    _cache[key] = t
    return t


def search(root: str, rules: list, query: str, limit: int = 8) -> list[dict]:
    """By words: files ranked by how often the query's words occur, each with its best passages."""
    words = [w for w in re.findall(r"\w{3,}", (query or "").lower())]
    if not words:
        return []
    scored = []
    for rel in files(root, rules):
        t = text(root, rel)
        low = t.lower()
        score = sum(low.count(w) for w in words) + sum(3 for w in words if w in rel.lower())
        if score:
            scored.append((score, rel, t))
    scored.sort(key=lambda x: -x[0])
    out = []
    for score, rel, t in scored[:limit]:
        paras = [p.strip() for p in re.split(r"\n\s*\n", t) if p.strip()]
        best = sorted(paras, key=lambda p: -sum(p.lower().count(w) for w in words))[:2]
        out.append({"path": rel, "score": score, "passages": [b[:900] for b in best]})
    return out


def subfolders(root: str, q: str = "", depth: int = 3) -> list[str]:
    base = Path(os.path.expanduser(root or ""))
    if not base.is_dir():
        return []
    out = []
    for d, dirs, _ in os.walk(base):
        dirs[:] = [x for x in dirs if not x.startswith(".")]
        rel = os.path.relpath(d, base)
        if rel == ".":
            continue
        if rel.count(os.sep) >= depth:
            dirs[:] = []
        if q.lower() in rel.lower():
            out.append(rel + "/")
        if len(out) > 200:
            break
    return sorted(out)
