"""EPUBs Zotero's reader can't open, fixed.

Zotero's reader (epub.js, in Firefox's engine) refuses an EPUB whose package file (the OPF) or pages declare XML 1.1:
the book opens blank or with an error, although other readers open it. Declaring XML 1.0 instead changes nothing
else in these books. Each fixed file's original is kept (in Hodhod's data folder, under epub-originals), and files
already checked are remembered by size and date, so an update only opens new or changed EPUBs.
"""
from __future__ import annotations

import json
import os
import re
import shutil
import tempfile
import zipfile
from pathlib import Path

_DECL = re.compile(rb"""^(\s*<\?xml[^>]*?version\s*=\s*)(["'])1\.1\2""")
_TEXT = (".opf", ".xhtml", ".html", ".htm", ".ncx", ".xml")


def needs_fix(path: Path) -> bool:
    """True if any package or page file in the EPUB declares XML 1.1."""
    try:
        with zipfile.ZipFile(path) as z:
            for info in z.infolist():
                if info.filename.lower().endswith(_TEXT) and _DECL.match(z.read(info)[:200]):
                    return True
    except (zipfile.BadZipFile, OSError, KeyError):
        return False
    return False


def fix(path: Path, originals: Path) -> bool:
    """Rewrite the EPUB with XML 1.0 declarations; the original goes to `originals` first. False if nothing changed."""
    if not needs_fix(path):
        return False
    keep = originals / path.parent.name / path.name
    keep.parent.mkdir(parents=True, exist_ok=True)
    if not keep.exists():
        shutil.copy2(path, keep)
    fd, tmp = tempfile.mkstemp(suffix=".epub", dir=str(path.parent))
    os.close(fd)
    try:
        with zipfile.ZipFile(path) as src, zipfile.ZipFile(tmp, "w") as out:
            # "mimetype" first and stored, as EPUB requires.
            names = sorted(src.infolist(), key=lambda i: i.filename != "mimetype")
            for info in names:
                data = src.read(info)
                if info.filename.lower().endswith(_TEXT):
                    data = _DECL.sub(rb"\g<1>\g<2>1.0\g<2>", data, count=1)
                kind = zipfile.ZIP_STORED if info.filename == "mimetype" else zipfile.ZIP_DEFLATED
                out.writestr(info, data, compress_type=kind)
        st = path.stat()
        os.replace(tmp, path)
        os.utime(path, (st.st_atime, st.st_mtime))   # Zotero's file sync sees no change in date
        return True
    finally:
        if os.path.exists(tmp):
            os.unlink(tmp)


def fix_all(folders: list[Path], data_dir: Path, on_progress=None) -> dict:
    """Check every EPUB under `folders` (new or changed ones only) and fix those Zotero can't open."""
    seen_file = data_dir / "epubs-checked.json"
    try:
        seen = json.loads(seen_file.read_text())
    except (OSError, ValueError):
        seen = {}
    originals = data_dir / "epub-originals"
    checked = fixed = failed = 0
    found = [p for f in folders if f and f.is_dir() for p in f.rglob("*.epub")]
    for i, p in enumerate(found):
        try:
            st = p.stat()
        except OSError:
            continue
        stamp = f"{st.st_size}:{int(st.st_mtime)}"
        if seen.get(str(p)) == stamp:
            continue
        checked += 1
        try:
            if fix(p, originals):
                fixed += 1
                st = p.stat()
            seen[str(p)] = f"{st.st_size}:{int(st.st_mtime)}"
        except Exception:
            failed += 1
        if on_progress and i % 50 == 0:
            on_progress(i, len(found))
    data_dir.mkdir(parents=True, exist_ok=True)
    seen_file.write_text(json.dumps(seen))
    return {"epubs": len(found), "checked": checked, "fixed": fixed, "failed": failed}
