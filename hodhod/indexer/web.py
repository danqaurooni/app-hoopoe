"""`hodhod web update | status [--json] | search QUERY`: the websites index (Settings → Index → Sources → Websites)."""
from __future__ import annotations

from pathlib import Path

from . import VERSION, conf_dir, ev
from .conf import load
from .notes import ollama_up


def db() -> Path:
    return conf_dir() / "web_db"


def manifest() -> Path:
    return conf_dir() / "web.manifest"


def _run(cmd: str, arg: str = "") -> int:
    from .. import __version__
    from .web_index import run
    c = load()
    try:
        run(cmd, arg, c["WEB_DOMAINS"], str(db()), str(manifest()), c["EMBED_MODEL"], c["WEB_MAX_PAGES"], __version__ or VERSION)
    except SystemExit as e:
        return e.code if isinstance(e.code, int) else (0 if e.code is None else 1)
    return 0


def update() -> int:
    if not load()["WEB_DOMAINS"].replace(" ", ""):
        if not db().is_dir():
            ev("web", "skipped", "No websites listed")
            return 0
        print("No websites listed: emptying the websites index.")
    if not ollama_up():
        print("Ollama isn't running (brew services start ollama).")
        ev("web", "failed", "Ollama not running")
        return 1
    return _run("update")


def status(as_json: bool = False) -> int:
    return _run("status", "--json" if as_json else "")


def search(q: str) -> int:
    return _run("search", q)
