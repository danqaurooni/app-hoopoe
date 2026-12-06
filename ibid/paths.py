"""Where Hodhod keeps things on a Mac, and the move from the names it had before.

Hodhod was Research Companion until 0.3, and its index was a separate tool, corpus-query. Their folders kept those
names until 0.19.8; from then on everything is named Hodhod:

    settings              ~/.config/ibid/settings.json                          (was ~/.config/research-companion)
    conversations cache   ~/Library/Application Support/Ibid                    (was …/Research Companion)
    synced records        ~/Library/Mobile Documents/com~apple~CloudDocs/Hodhod   (was …/Research Companion)
    index settings        ~/.config/ibid/index      index.conf, notes_db, ocr   (was ~/.config/corpus-query)
    index read copy       ~/.local/share/ibid/index/read-index                  (was ~/.local/share/corpus-query)
    index log             ~/Library/Logs/Ibid/index.log                         (was ~/Library/Logs/corpus-query.log)

`migrate()` moves each old folder to its new place the first time Hodhod starts (server or command line), leaves a
link at the old place for anything that still looks there, and points the settings at the new folders. A folder
already moved on another Mac through iCloud is just picked up. When both an old and a new folder hold files (iCloud
created the new one empty, or both Macs wrote), the old one's files are moved in beside the new one's: synced
records are one file per change with unique names, so nothing is overwritten.

The zotero-mcp index itself (~/.config/zotero-mcp) belongs to zotero-mcp and keeps its name.
"""
from __future__ import annotations

import json
import os
import shutil
from pathlib import Path

HOME = Path.home()
SETTINGS = HOME / ".config/ibid/settings.json"

INDEX_CONF_DIR = HOME / ".config/ibid/index"
INDEX_SHARE = HOME / ".local/share/ibid/index"
READ_ROOT = INDEX_SHARE / "read-index"
INDEX_LOG = HOME / "Library/Logs/Ibid/index.log"

OLD_INDEX_CONF_DIR = HOME / ".config/corpus-query"
OLD_INDEX_SHARE = HOME / ".local/share/corpus-query"
OLD_INDEX_LOG = HOME / "Library/Logs/corpus-query.log"

DATA_DIR = "~/Library/Application Support/Ibid"
SYNC_DIR = "~/Library/Mobile Documents/com~apple~CloudDocs/Hodhod"
OLD_DATA_DIRS = ("~/Library/Application Support/Research Companion",)
OLD_SYNC_DIRS = ("~/Library/Mobile Documents/com~apple~CloudDocs/Research Companion",)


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

    note("Index settings", OLD_INDEX_CONF_DIR, INDEX_CONF_DIR, move(OLD_INDEX_CONF_DIR, INDEX_CONF_DIR))
    note("Index read copy", OLD_INDEX_SHARE, INDEX_SHARE, move(OLD_INDEX_SHARE, INDEX_SHARE))
    note("Index log", OLD_INDEX_LOG, INDEX_LOG, move(OLD_INDEX_LOG, INDEX_LOG))
    # Settings in index.conf that name the old folders.
    conf = INDEX_CONF_DIR / "index.conf"
    if conf.is_file():
        text = conf.read_text(encoding="utf-8", errors="replace")
        new_text = (text.replace(str(OLD_INDEX_LOG), str(INDEX_LOG)).replace("$HOME/Library/Logs/corpus-query.log", str(INDEX_LOG))
                    .replace(str(OLD_INDEX_CONF_DIR), str(INDEX_CONF_DIR)).replace("$HOME/.config/corpus-query", str(INDEX_CONF_DIR)))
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
                    done = move(Path(os.path.expanduser(cur)), Path(os.path.expanduser(new)), link=False)
                    note("Conversations" if key == "sync_dir" else "Conversation cache", cur, new, done)
                    s[key] = new
                    changed = True
            if changed:
                SETTINGS.write_text(json.dumps(s, indent=2), encoding="utf-8")
    return out
