"""The index's versions: a version (snapshot.json) given after each successful update; the copy Hoopoe searches
(read-index/current, an instant APFS clone, swapped in at once, so an update never disturbs a search); and the
index as one file (.hoopoesnap) to move it to another Mac or keep as a backup."""
from __future__ import annotations

import contextlib
import hashlib
import importlib.metadata as md
import io
import json
import os
import shutil
import socket
import subprocess
import tarfile
import tempfile
import time
from pathlib import Path

from . import HOME, SNAP_META, ZMCP_DIR, busy, conf_dir, ev, pretty, prog, read_root, say
from .conf import load, save


def _host() -> str:
    return socket.gethostname().split(".")[0]


def _field(p: Path, key: str) -> str:
    try:
        return str(json.loads(p.read_text()).get(key) or "")
    except (OSError, ValueError):
        return ""


def _clone(src: Path, dest: Path) -> None:
    """A copy of a folder: an APFS clone (instant, no space) where the disk allows, else a plain copy."""
    if subprocess.run(["cp", "-cR", str(src), str(dest)], capture_output=True).returncode != 0:
        if dest.exists():
            shutil.rmtree(dest, ignore_errors=True)
        shutil.copytree(src, dest, symlinks=True)


def _status_json(module) -> dict:
    out = io.StringIO()
    try:
        with contextlib.redirect_stdout(out):
            module.status(as_json=True)
        return json.loads(out.getvalue().strip().splitlines()[-1])
    except Exception:
        return {}


def stamp() -> int:
    """Give the index a new version, after a successful update or rebuild."""
    from . import notes, web, zmcp
    c = load()
    try:
        stats = zmcp.stats()
    except Exception as e:
        say(f"WARNING: couldn't count the index's items ({e})")
        stats = {}
    now = time.time()
    meta = {"format": 1, "id": time.strftime("%Y%m%d-%H%M%S", time.gmtime(now)) + "-" + _host(), "created": now,
            "created_iso": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(now)), "host": _host(),
            "embedding_model": c["EMBED_MODEL"], "coverage": c["COVERAGE"]}
    for k, dist in (("zotero_mcp", "zotero-mcp-server"), ("chromadb", "chromadb")):
        try:
            meta[k] = md.version(dist)
        except md.PackageNotFoundError:
            pass
    meta.update(stats)
    if notes.db().is_dir():
        n = _status_json(notes)
        if n:
            meta["notes"] = {k: n.get(k) for k in ("notes", "passages", "vault", "model")}
    if web.db().is_dir():
        w = _status_json(web)
        if w:
            meta["web"] = {k: w.get(k) for k in ("pages", "passages", "sites")}
    SNAP_META.parent.mkdir(parents=True, exist_ok=True)
    SNAP_META.write_text(json.dumps(meta, indent=2))
    print(f"Index version {meta['id']}", flush=True)
    return 0


def publish() -> int:
    """Hoopoe's copy of the index: a clone of the index (and the notes and websites indexes) under its version, made
    current at once; the previous copy is kept while a search may still be reading it."""
    from . import notes, web
    if not (ZMCP_DIR / "chroma_db").is_dir():
        return 1
    if busy("zotero-mcp update-db"):
        print("An index update is running; Hoopoe's copy is refreshed when it finishes.")
        return 1
    root = read_root()
    root.mkdir(parents=True, exist_ok=True)
    vid = _field(SNAP_META, "id") or f"unversioned-{int(time.time())}"
    dest = root / vid
    if not (dest / "chroma_db").is_dir():
        inc = root / ".incoming"
        shutil.rmtree(inc, ignore_errors=True)
        inc.mkdir()
        try:
            _clone(ZMCP_DIR / "chroma_db", inc / "chroma_db")
        except OSError as e:
            print(f"Couldn't copy the index for reading ({e}).")
            return 1
        if SNAP_META.exists():
            shutil.copy2(SNAP_META, inc / "snapshot.json")
        for d in (notes.db(), web.db()):
            if d.is_dir():
                _clone(d, inc / d.name)
        shutil.rmtree(dest, ignore_errors=True)
        os.replace(inc, dest)
    cur = root / "current"
    prev = os.readlink(cur) if cur.is_symlink() else None
    tmp = root / ".current-new"
    tmp.unlink(missing_ok=True)
    os.symlink(vid, tmp)
    os.replace(tmp, cur)   # atomic: a search sees the old copy or the new one, never neither
    for d in root.iterdir():   # keep the current and the previous copy
        if d.is_dir() and not d.is_symlink() and d.name not in (vid, prev) and not d.name.startswith("."):
            shutil.rmtree(d, ignore_errors=True)
    print(f"Read copy updated ({vid}).", flush=True)
    ev("publish", "done", "Read copy updated", id=vid)
    return 0


def _ocr_quality(state: Path) -> dict:
    """The index's text quality, as the last update measured it (0.42.6: over every item, not the PDFs OCR touched)."""
    import json
    from . import conf_dir
    try:
        return json.loads((conf_dir() / "text-quality.json").read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return {}


def info(as_json: bool = False) -> int:
    c = load()
    try:
        meta = json.loads(SNAP_META.read_text()) if SNAP_META.exists() else {"id": None}
    except (OSError, ValueError) as e:
        meta = {"id": None, "error": f"unreadable {SNAP_META}: {e}"}
    cur = read_root() / "current"
    read = {"path": os.path.realpath(cur / "chroma_db") if cur.exists() else None,
            "id": os.path.basename(os.path.realpath(cur)) if cur.exists() else None}
    state = Path(c["STATE_DIR"])

    def n(name):
        p = state / f"{name}.txt"
        return sum(1 for _ in open(p, encoding="utf-8", errors="replace")) if p.exists() else 0
    out = {"index": meta, "read_copy": read,
           "ocr": {"enabled": c["OCR_ENABLED"] == "yes", "done": n("done"), "failed": n("failed"), "has_text": n("hastext"),
                   "quality": _ocr_quality(state)},
           "busy": busy("zotero-mcp update-db|ocrmypdf")}
    if as_json:
        print(json.dumps(out))
        return 0
    if not meta.get("id"):
        print(f"Index version: none yet (made after the next successful update: {prog()} index update)")
    else:
        print(f"Index version: {meta['id']}  (made {meta.get('created_iso')} on {meta.get('host')})")
        print(f"  items {meta.get('items', '?')}, passages {meta.get('passages', '?')}, extraction failed {meta.get('failed', '?')}")
        print("  " + ", ".join(f"{label} {meta[k]}" for k, label in (("embedding_model", "embedding"), ("coverage", "coverage"),
                                                                     ("zotero_mcp", "zotero-mcp"), ("chromadb", "chromadb")) if meta.get(k)))
    if meta.get("notes"):
        nn = meta["notes"]
        print(f"  notes: {nn.get('notes')} notes, {nn.get('passages')} passages (vault {nn.get('vault')})")
    if meta.get("web"):
        w = meta["web"]
        print(f"  websites: {w.get('pages')} pages, {w.get('passages')} passages ({w.get('sites')})")
    print(f"Read copy for apps: {read['id'] or f'none ({prog()} snapshot publish)'}")
    o = out["ocr"]
    print(f"OCR {'on' if o['enabled'] else 'off'}: {o['done']} done, {o['failed']} failed, {o['has_text']} already had text")
    if out["busy"]:
        print("An update or OCR is running now.")
    return 0


def export(dest: str) -> int:
    """The last complete version of the index (Hoopoe's copy, made only when an update finishes) as one file. An
    update that is running, paused or was interrupted is in the working index, never in a snapshot."""
    from . import notes, web
    folder = Path(dest)
    if not dest or not folder.is_dir():
        print(f"Usage: {prog()} snapshot export FOLDER  (an existing folder)")
        return 1
    cur = read_root() / "current"
    src = Path(os.path.realpath(cur)) if cur.exists() else None
    if not src or not (src / "chroma_db").is_dir():
        # No copy yet (an index from before them): the working index, only when no update is touching it.
        if busy("zotero-mcp update-db|ocrmypdf") or (conf_dir() / "files.manifest.pending").exists():
            print("There's no complete version of the index to export yet: let the update finish first.")
            return 1
        if not (ZMCP_DIR / "chroma_db").is_dir():
            print(f"No index found at {pretty(ZMCP_DIR / 'chroma_db')}")
            return 1
        if not SNAP_META.exists():
            print("Giving the index a version first...")
            stamp()
        if publish() != 0:
            return 1
        src = Path(os.path.realpath(cur))
    meta = src / "snapshot.json"
    vid = _field(meta, "id")
    if not vid:
        print("The index's last complete version has no version number; run an update first.")
        return 1
    out = folder / f"hoopoe-index-{vid}.hoopoesnap"   # (.hodhodsnap until 0.32, .ibidsnap until 0.27, .cqsnap before 0.19.8: all still imported)
    if out.exists():
        print(f"{pretty(out)} already exists (same version).")
        ev("export", "done", "Already exported", file=str(out))
        return 0
    tmp = Path(tempfile.mkdtemp(prefix="hoopoe-snap."))
    try:
        (tmp / "zotero-mcp").mkdir()
        try:
            _clone(src / "chroma_db", tmp / "zotero-mcp/chroma_db")
        except OSError:
            print("Couldn't stage the index for export (disk space?).")
            return 1
        shutil.copy2(meta, tmp / "zotero-mcp/snapshot.json")
        if (ZMCP_DIR / "config.json").exists():
            shutil.copy2(ZMCP_DIR / "config.json", tmp / "zotero-mcp/config.json")
        for d in ("notes_db", "web_db"):
            if (src / d).is_dir():
                _clone(src / d, tmp / d)
        for f, name in ((conf_dir() / "files.manifest", "files.manifest"), (notes.manifest(), "notes.manifest"), (web.manifest(), "web.manifest")):
            if f.exists():
                shutil.copy2(f, tmp / name)
        ev("export", "start", "Checksumming the index")
        print(f"Checksumming the index ({vid})...", flush=True)
        h = hashlib.sha256()
        with open(tmp / "zotero-mcp/chroma_db/chroma.sqlite3", "rb") as fh:
            for block in iter(lambda: fh.read(1 << 20), b""):
                h.update(block)
        files = [p for p in (tmp / "zotero-mcp").rglob("*") if p.is_file()]
        size_kb = sum(p.stat().st_size for p in files) // 1024
        m = json.loads(meta.read_text()) | {"sqlite_sha256": h.hexdigest(), "files": len(files), "size_kb": size_kb}
        (tmp / "manifest.json").write_text(json.dumps(m, indent=2))
        print(f"Writing {pretty(out)} ({size_kb // 1024} MB; this takes a while)...", flush=True)
        ev("export", "progress", f"Writing {size_kb // 1024} MB")
        partial = Path(str(out) + ".partial")
        try:
            with tarfile.open(partial, "w") as tar:
                for name in ["manifest.json", "zotero-mcp", "files.manifest", "notes_db", "notes.manifest", "web_db", "web.manifest"]:
                    if (tmp / name).exists():
                        tar.add(tmp / name, arcname=name)
            os.replace(partial, out)
        except OSError:
            partial.unlink(missing_ok=True)
            print("Export failed (disk full? a FAT32 drive can't hold files over 4 GB).")
            ev("export", "failed", "Export failed")
            return 1
        print(f"Done: {pretty(out)}")
        ev("export", "done", "Exported", file=str(out), id=vid)
        return 0
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


def inspect(file: str, as_json: bool = False) -> int:
    p = Path(file)
    if not p.is_file():
        print(f"No such file: {file}")
        return 1
    try:
        with tarfile.open(p) as tar:
            snap = json.load(tar.extractfile("manifest.json"))
    except Exception:
        print(json.dumps({"error": "not a snapshot file"}) if as_json else "Not an Hoopoe snapshot file.")
        return 1
    cur = json.loads(SNAP_META.read_text()) if SNAP_META.exists() else {}
    c, s = cur.get("created"), snap.get("created")
    rel = "none" if not c else "same" if snap.get("id") == cur.get("id") else "newer" if (s or 0) > c else "older"
    if as_json:
        print(json.dumps({"snapshot": snap, "current": cur, "relation": rel}))
        return 0
    print(f"Snapshot {snap.get('id')}  made {snap.get('created_iso')} on {snap.get('host')}")
    print(f"  items {snap.get('items', '?')}, passages {snap.get('passages', '?')}, extraction failed {snap.get('failed', '?')}, {snap.get('size_kb', 0) // 1024} MB")
    print(f"This Mac: {cur.get('id') or 'no versioned index'}")
    print({"none": "This Mac has no versioned index.", "same": "Same version as this Mac.",
           "newer": "Newer than this Mac's index.", "older": "OLDER than this Mac's index."}[rel])
    return 0


def import_(file: str, force: bool = False) -> int:
    from . import notes, web
    p = Path(file)
    if not p.is_file():
        print(f"Usage: {prog()} snapshot import FILE [--force]")
        return 1
    if busy("zotero-mcp update-db|ocrmypdf"):
        print("An index update or OCR is running. Import when it finishes.")
        return 1
    try:
        with tarfile.open(p) as tar:
            snap = json.load(tar.extractfile("manifest.json"))
    except Exception:
        print("Not an Hoopoe snapshot file.")
        return 1
    cur = json.loads(SNAP_META.read_text()) if SNAP_META.exists() else {}
    if cur.get("created"):
        rel = "same" if snap.get("id") == cur.get("id") else "newer" if (snap.get("created") or 0) > cur["created"] else "older"
        if rel == "same" and not force:
            print("This Mac already has this version. Use --force to reinstall it.")
            return 3
        if rel == "older" and not force:
            print("This snapshot is OLDER than this Mac's index. Use --force to install it anyway.")
            return 3
    stage = HOME / f".config/.zotero-mcp.import-{time.strftime('%Y%m%d-%H%M%S')}"
    stage.mkdir(parents=True)
    try:
        ev("import", "start", "Unpacking the snapshot")
        print("Unpacking (large; this takes a while)...", flush=True)
        try:
            with tarfile.open(p) as tar:
                tar.extractall(stage, filter="data") if hasattr(tarfile, "data_filter") else tar.extractall(stage)
        except Exception as e:
            print(f"Unpacking failed (disk space?): {e}")
            ev("import", "failed", "Unpacking failed")
            return 1
        ev("import", "progress", "Verifying")
        want = _field(stage / "manifest.json", "sqlite_sha256")
        h = hashlib.sha256()
        with open(stage / "zotero-mcp/chroma_db/chroma.sqlite3", "rb") as fh:
            for block in iter(lambda: fh.read(1 << 20), b""):
                h.update(block)
        if not want or h.hexdigest() != want:
            print("The snapshot is damaged (checksum mismatch). Nothing was changed.")
            ev("import", "failed", "Checksum mismatch")
            return 1
        prev = HOME / ".config/zotero-mcp.previous"   # one previous index, for going back
        shutil.rmtree(prev, ignore_errors=True)
        if ZMCP_DIR.exists():
            os.replace(ZMCP_DIR, prev)
        os.replace(stage / "zotero-mcp", ZMCP_DIR)
        cd = conf_dir()
        cd.mkdir(parents=True, exist_ok=True)
        if (stage / "files.manifest").exists():
            shutil.copy2(stage / "files.manifest", cd / "files.manifest")
        for d, mf, label in ((notes.db(), notes.manifest(), "Notes"), (web.db(), web.manifest(), "Websites")):
            if (stage / d.name).is_dir():
                old = Path(str(d) + ".previous")
                shutil.rmtree(old, ignore_errors=True)
                if d.exists():
                    os.replace(d, old)
                os.replace(stage / d.name, d)
                if (stage / mf.name).exists():
                    shutil.copy2(stage / mf.name, mf)
                print(f"{label} index installed from the snapshot.")
    finally:
        shutil.rmtree(stage, ignore_errors=True)
    host = _field(SNAP_META, "host")
    c = load()
    if c["OCR_ENABLED"] == "yes" and host and host != _host():
        c["OCR_ENABLED"] = "no"
        save(c)
        print(f"OCR turned off on this Mac: {host} OCRs, and its OCR'd PDFs arrive here through sync.")
    vid = _field(SNAP_META, "id")
    print(f"Installed {vid}. The previous index is in ~/.config/zotero-mcp.previous.")
    ev("import", "done", "Installed", id=vid)
    return publish()
