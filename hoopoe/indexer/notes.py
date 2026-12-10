"""`hoopoe notes update | status [--json] | search QUERY`: the Obsidian notes index."""
from __future__ import annotations

import urllib.request
from pathlib import Path

from . import conf_dir, ev, prog
from .conf import load


def db() -> Path:
    return conf_dir() / "notes_db"


def manifest() -> Path:
    return conf_dir() / "notes.manifest"


def ollama_up() -> bool:
    try:
        urllib.request.urlopen("http://localhost:11434/api/tags", timeout=5)
        return True
    except Exception:
        return False


def _run(cmd: str, arg: str = "") -> int:
    from .notes_index import run
    c = load()
    try:
        run(cmd, arg, c["VAULT_DIR"], str(db()), str(manifest()), c["EMBED_MODEL"], c["NOTES_EXCLUDE"])
    except SystemExit as e:
        return e.code if isinstance(e.code, int) else (0 if e.code is None else 1)
    return 0


def update() -> int:
    c = load()
    if c["NOTES_ENABLED"] != "yes":
        print(f"Notes indexing is off (tick a vault in Settings → Index → Sources, or: {prog()} index set NOTES_ENABLED yes).")
        ev("notes", "skipped", "Notes indexing is off")
        return 0
    for v in [x for x in c["VAULT_DIR"].split("|") if x]:
        if not Path(v).is_dir():
            print(f"Vault not found: {v}")
            ev("notes", "failed", "Vault not found")
            return 1
    if not ollama_up():
        print("Ollama isn't running (brew services start ollama).")
        ev("notes", "failed", "Ollama not running")
        return 1
    return _run("update")


def status(as_json: bool = False) -> int:
    return _run("status", "--json" if as_json else "")


def search(q: str) -> int:
    return _run("search", q)
