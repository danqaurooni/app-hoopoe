"""The big libraries (numpy, chromadb, zotero-mcp), loaded once and in one order (0.44.74).

Python lets two threads import modules that need each other at the same moment, and one of them can be left half-loaded
for as long as the program runs. With numpy that shows as "maximum recursion depth exceeded" on every search until
Hoopoe is restarted. Searches in the library, in the notes and in the sites, the list of works and the reranker each
imported them on their own; now each calls `reader()` or `search()` first, and waits for the one that is loading them.
"""
from __future__ import annotations

import importlib
import logging
import threading

log = logging.getLogger("hoopoe.loads")
_first, _second = threading.Lock(), threading.Lock()
_done: set[str] = set()


def _load(what: str, lock: threading.Lock, names: tuple) -> None:
    if what in _done:
        return
    with lock:
        if what in _done:
            return
        for n in names:
            try:
                importlib.import_module(n)
            except Exception as e:   # missing here: whoever needs it says so, with its own import
                log.warning("couldn't load %s: %s: %s", n, type(e).__name__, e)
        _done.add(what)


def reader() -> None:
    """What reads Zotero's database: quick, so the @ list doesn't wait for the rest."""
    _load("reader", _first, ("numpy", "zotero_mcp.local_db"))


def search() -> None:
    """What the searches need."""
    reader()
    _load("search", _second, ("chromadb", "zotero_mcp.semantic_search"))


def warm() -> None:
    """All of it, in the background, as Hoopoe starts."""
    threading.Thread(target=search, daemon=True, name="loads").start()
