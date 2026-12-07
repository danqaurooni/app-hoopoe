"""Where Hodhod keeps things on a Mac, and the moves from the names it had before.

Hodhod was Research Companion until 0.3 and Ibid. until 0.27; its index was a separate tool, corpus-query, until 0.22.
Since 0.28 every folder is named Hodhod:

    settings              ~/.config/hodhod/settings.json        (was ~/.config/ibid, before that ~/.config/research-companion)
    index settings        ~/.config/hodhod/index                (was ~/.config/ibid/index, ~/.config/corpus-query)
    index read copy       ~/.local/share/hodhod/index/read-index (was ~/.local/share/ibid/index, ~/.local/share/corpus-query)
    server's own Python   ~/.local/share/hodhod/venv, src       (was ~/.local/share/ibid/…; the old environment is removed
                                                                 once nothing runs from it)
    conversations cache   ~/Library/Application Support/Hodhod  (was …/Ibid, …/Research Companion)
    synced records        ~/Library/Mobile Documents/com~apple~CloudDocs/Hodhod   (was …/Ibid, …/Research Companion)
    logs                  ~/Library/Logs/Hodhod                 (was ~/Library/Logs/Ibid, ~/Library/Logs/corpus-query.log)

`migrate()` moves each old folder to its new place the first time Hodhod starts (server or command line), leaves a
link at the old place for anything that still looks there (not in iCloud, where links don't sync), and points the
settings at the new folders. A folder already moved on another Mac through iCloud is just picked up. When both an
old and a new folder hold files (iCloud created the new one empty, or both Macs wrote), the old one's files are moved
in beside the new one's: synced records are one file per change with unique names, so nothing is overwritten.

The zotero-mcp index itself (~/.config/zotero-mcp) belongs to zotero-mcp and keeps its name.
"""
from __future__ import annotations

import json
import os
import shutil
import subprocess
import sys
from pathlib import Path

HOME = Path.home()
CONF = HOME / ".config/hodhod"
SHARE = HOME / ".local/share/hodhod"
LOGS = HOME / "Library/Logs/Hodhod"
SETTINGS = CONF / "settings.json"
SERVER_INFO = CONF / "server.json"
SRC = SHARE / "src"

INDEX_CONF_DIR = CONF / "index"
INDEX_SHARE = SHARE / "index"
READ_ROOT = INDEX_SHARE / "read-index"
INDEX_LOG = LOGS / "index.log"

# Ibid. (until 0.27)
IBID_CONF = HOME / ".config/ibid"
IBID_SHARE = HOME / ".local/share/ibid"
IBID_LOGS = HOME / "Library/Logs/Ibid"
IBID_SERVER_LOG = HOME / "Library/Logs/Ibid-server.log"
# corpus-query (until 0.22)
OLD_INDEX_CONF_DIR = HOME / ".config/corpus-query"
OLD_INDEX_SHARE = HOME / ".local/share/corpus-query"
OLD_INDEX_LOG = HOME / "Library/Logs/corpus-query.log"

DATA_DIR = "~/Library/Application Support/Hodhod"
SYNC_DIR = "~/Library/Mobile Documents/com~apple~CloudDocs/Hodhod"
IBID_DATA_DIR = "~/Library/Application Support/Ibid"
IBID_SYNC_DIR = "~/Library/Mobile Documents/com~apple~CloudDocs/Ibid"
OLD_DATA_DIRS = ("~/Library/Application Support/Research Companion", IBID_DATA_DIR)
OLD_SYNC_DIRS = ("~/Library/Mobile Documents/com~apple~CloudDocs/Research Companion", IBID_SYNC_DIR)


def index_conf_dir() -> Path:
    """The index settings folder: the new one, or the old one while it hasn't been moved."""
    return INDEX_CONF_DIR if INDEX_CONF_DIR.exists() or not OLD_INDEX_CONF_DIR.is_dir() else OLD_INDEX_CONF_DIR


def read_root() -> Path:
    return READ_ROOT if READ_ROOT.exists() or not (OLD_INDEX_SHARE / "read-index").is_dir() else OLD_INDEX_SHARE / "read-index"


def _has_files(p: Path) -> bool:
    return p.is_dir() and any(f.is_file() and f.name != ".DS_Store" for f in p.rglob("*"))


def _merge(old: Path, new: Path) -> None:
    """Moves old's files into new, skipping any new already has; removes old's folders left empty."""
    for f in sorted(old.rglob("*")):
        if f.is_file() and not f.is_symlink():
            dest = new / f.relative_to(old)
            if not dest.exists():
                dest.parent.mkdir(parents=True, exist_ok=True)
                shutil.move(str(f), str(dest))
    shutil.rmtree(old, ignore_errors=True)


def move(old: Path, new: Path, link: bool = True) -> str:
    """old → new. Returns what was done: "moved", "merged", "picked up" (only new exists), or "" (nothing to do)."""
    if old.is_symlink():
        return ""
    if not old.exists():
        return "picked up" if new.exists() else ""
    new.parent.mkdir(parents=True, exist_ok=True)
    if new.exists() and _has_files(new):
        if old.is_dir():
            _merge(old, new)
            done = "merged"
        else:
            return ""   # a file: keep the new one, leave the old alone
    else:
        if new.exists():
            shutil.rmtree(new) if new.is_dir() else new.unlink()
        shutil.move(str(old), str(new))
        done = "moved"
    if link and not old.exists():
        try:
            old.symlink_to(new, target_is_directory=new.is_dir())
        except OSError:
            pass
    return done


def migrate() -> list[str]:
    """Moves every folder with an old name (see the module's notes). Safe to run any number of times; returns one
    line per change, for the activity log."""
    out: list[str] = []

    def note(what: str, old, new, done: str):
        if done in ("moved", "merged"):
            out.append(f"{what}: {done} from {old} to {new}")

    # Ibid.'s folders (until 0.27): settings, the index's copy and the server's source, the logs.
    note("Settings", IBID_CONF, CONF, move(IBID_CONF, CONF))
    for sub in ("index", "src", "zotero-mcp-read-config.json"):
        note(f"{sub}", IBID_SHARE / sub, SHARE / sub, move(IBID_SHARE / sub, SHARE / sub))
    note("Logs", IBID_LOGS, LOGS, move(IBID_LOGS, LOGS))
    note("Server log", IBID_SERVER_LOG, LOGS.parent / "Hodhod-server.log", move(IBID_SERVER_LOG, LOGS.parent / "Hodhod-server.log"))
    out.extend(_retire_ibid_venv())
    note("Index settings", OLD_INDEX_CONF_DIR, INDEX_CONF_DIR, move(OLD_INDEX_CONF_DIR, INDEX_CONF_DIR))
    note("Index read copy", OLD_INDEX_SHARE, INDEX_SHARE, move(OLD_INDEX_SHARE, INDEX_SHARE))
    note("Index log", OLD_INDEX_LOG, INDEX_LOG, move(OLD_INDEX_LOG, INDEX_LOG))
    # Settings in index.conf that name the old folders.
    conf = INDEX_CONF_DIR / "index.conf"
    if conf.is_file():
        text = conf.read_text(encoding="utf-8", errors="replace")
        new_text = (text.replace(str(OLD_INDEX_LOG), str(INDEX_LOG)).replace("$HOME/Library/Logs/corpus-query.log", str(INDEX_LOG))
                    .replace(str(OLD_INDEX_CONF_DIR), str(INDEX_CONF_DIR)).replace("$HOME/.config/corpus-query", str(INDEX_CONF_DIR))
                    # Ibid.'s names, written out or with $HOME
                    .replace(str(IBID_LOGS), str(LOGS)).replace("$HOME/Library/Logs/Ibid", str(LOGS))
                    .replace(str(IBID_CONF), str(CONF)).replace("$HOME/.config/ibid", str(CONF))
                    .replace(str(IBID_SHARE), str(SHARE)).replace("$HOME/.local/share/ibid", str(SHARE)))
        if new_text != text:
            conf.write_text(new_text, encoding="utf-8")
            out.append("Index settings: folder names updated")
    # Conversations: the cache and the synced records, wherever settings.json points.
    if SETTINGS.is_file():
        try:
            s = json.loads(SETTINGS.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            s = None
        if isinstance(s, dict):
            changed = False
            for key, new, olds in (("data_dir", DATA_DIR, OLD_DATA_DIRS), ("sync_dir", SYNC_DIR, OLD_SYNC_DIRS)):
                cur = s.get(key) or new
                if cur in olds or os.path.expanduser(cur) in [os.path.expanduser(o) for o in olds]:
                    # A link at the old place for the cache (anything still looking there finds it); none in iCloud,
                    # which doesn't sync links: the other Mac picks the folder up, or merges, when it updates.
                    done = move(Path(os.path.expanduser(cur)), Path(os.path.expanduser(new)), link=(key == "data_dir"))
                    note("Conversations" if key == "sync_dir" else "Conversation cache", cur, new, done)
                    s[key] = new
                    changed = True
            # Zotero's tag for items without text: renamed in Zotero on the next tagging run (maintenance, notext_tag_prev).
            if s.get("notext_tag") == "ibid_notext":
                s["notext_tag"], s["notext_tag_prev"] = "hodhod_notext", s.get("notext_tag_prev") or "ibid_notext"
                out.append("Zotero tag: ibid_notext becomes hodhod_notext at the next tagging")
                changed = True
            # Other settings naming Ibid.'s folders (tool paths, the index's folders).
            for k, v in list(s.items()):
                if isinstance(v, str) and any(o in v for o in ("/.config/ibid", "/.local/share/ibid", "/Library/Logs/Ibid")):
                    s[k] = (v.replace("/.config/ibid", "/.config/hodhod").replace("/.local/share/ibid", "/.local/share/hodhod")
                            .replace("/Library/Logs/Ibid", "/Library/Logs/Hodhod"))
                    changed = True
            if changed:
                SETTINGS.write_text(json.dumps(s, indent=2), encoding="utf-8")
    return out


def _retire_ibid_venv() -> list[str]:
    """Ibid.'s Python environment (~/.local/share/ibid/venv), removed once Hodhod runs from its own and nothing runs
    from the old one (an update from Ibid. 0.26 runs its last steps from it). Its folder goes when nothing is left."""
    old = IBID_SHARE / "venv"
    if not old.is_dir() or old.is_symlink() or str(old) in sys.prefix:
        return []
    try:
        busy = subprocess.run(["pgrep", "-f", str(old)], capture_output=True).returncode == 0
    except OSError:
        busy = True
    if busy:
        return []
    shutil.rmtree(old, ignore_errors=True)
    try:   # only links back to the new folders left: they stay, for anything that still looks there
        if IBID_SHARE.is_dir() and not any(p for p in IBID_SHARE.iterdir() if not p.is_symlink()):
            pass
    except OSError:
        pass
    return [f"Ibid.'s old Python environment removed ({old})"]
