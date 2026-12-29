"""Zotero's database, watched (0.42.3): when Zotero writes to it, the contexts made from tags are checked against it.

Zotero tells no other program what changes, so Hoopoe asks macOS (kqueue) to tell it when Zotero's database or its
write-ahead log is written to. Zotero writes in bursts (a sync, an import), so the check waits for a few quiet
seconds. Then it asks Zotero's local API for the library's version: unchanged (Hoopoe's own tags change it too, but
nothing else), nothing more is done. Changed: each context with tags is worked out again, and saved only if its items
differ. Nothing is read from Zotero while Zotero is idle, and nothing before a question.

    start(on_change)   watch in a thread; on_change() is called after each quiet burst of writes (macOS only)
    library_version()  Zotero's library version, from its local API; None if Zotero doesn't answer
"""
from __future__ import annotations

import os
import select
import threading
import time
import urllib.request
from pathlib import Path

QUIET = 3.0   # seconds without a write before the burst counts as done


def library_version() -> int | None:
    try:
        with urllib.request.urlopen("http://localhost:23119/api/users/0/items?limit=1&format=keys", timeout=5) as r:
            v = r.headers.get("Last-Modified-Version")
            return int(v) if v else None
    except Exception:
        return None


def zotero_db() -> Path | None:
    try:
        from . import loads
        loads.reader()
        from zotero_mcp.local_db import LocalZoteroReader
        p = Path(LocalZoteroReader().db_path)
    except Exception:
        p = Path.home() / "Zotero" / "zotero.sqlite"
    return p if p.exists() else None


def _watch(db: Path, on_change) -> None:
    kq = select.kqueue()
    flags = select.KQ_NOTE_WRITE | select.KQ_NOTE_EXTEND | select.KQ_NOTE_DELETE | select.KQ_NOTE_RENAME
    fds: dict[str, int] = {}

    def arm() -> None:
        # The database, its write-ahead log (made and removed as Zotero opens and closes), and their folder (so a new
        # log is noticed). Each file is watched by an open descriptor: one removed is watched again when it's back.
        for p in (str(db), str(db) + "-wal", str(db.parent)):
            if p in fds:
                continue
            try:
                fd = os.open(p, os.O_RDONLY | getattr(os, "O_EVTONLY", 0))
            except OSError:
                continue
            fds[p] = fd
            kq.control([select.kevent(fd, select.KQ_FILTER_VNODE, select.KQ_EV_ADD | select.KQ_EV_CLEAR, flags)], 0)

    arm()
    dirty_since = None
    while True:
        evs = kq.control(None, 8, QUIET if dirty_since else None)
        for e in evs:
            if e.fflags & (select.KQ_NOTE_DELETE | select.KQ_NOTE_RENAME):
                p = next((k for k, v in fds.items() if v == e.ident), None)
                if p:
                    os.close(fds.pop(p))
        if evs:
            arm()
            dirty_since = time.time()
        elif dirty_since and time.time() - dirty_since >= QUIET:
            dirty_since = None
            try:
                on_change()
            except Exception:
                pass


def start(on_change) -> bool:
    """Watches Zotero's database in a thread. False where it can't (not macOS, or no database found)."""
    db = zotero_db()
    if not db or not hasattr(select, "kqueue"):
        return False
    threading.Thread(target=_watch, args=(db, on_change), daemon=True, name="zotero-watch").start()
    return True
