"""Where Hoopoe keeps things on a Mac, and the moves from the names it had before.

Hoopoe was Research Companion until 0.3, Ibid. until 0.27 and Hodhod (the hoopoe in Persian) until 0.32; its index
was a separate tool, corpus-query, until 0.22. Since 0.33 every folder is named Hoopoe:

    settings              ~/.config/hoopoe/settings.json        (was ~/.config/hodhod, ~/.config/ibid, ~/.config/research-companion)
    index settings        ~/.config/hoopoe/index                (was …/hodhod/index, …/ibid/index, ~/.config/corpus-query)
    index read copy       ~/.local/share/hoopoe/index/read-index (was …/hodhod/index, …/ibid/index, ~/.local/share/corpus-query)
    server's own Python   ~/.local/share/hoopoe/venv, src       (was ~/.local/share/hodhod/…, ~/.local/share/ibid/…; an
                                                                 old environment is removed once nothing runs from it)
    conversations cache   ~/Library/Application Support/Hoopoe  (was …/Hodhod, …/Ibid, …/Research Companion)
    synced records        ~/Library/Mobile Documents/com~apple~CloudDocs/Hoopoe   (was …/Hodhod, …/Ibid, …/Research Companion)
    logs                  ~/Library/Logs/Hoopoe                 (was ~/Library/Logs/Hodhod, …/Ibid, ~/Library/Logs/corpus-query.log)

`migrate()` moves each old folder to its new place the first time Hoopoe starts (server or command line), leaves a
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
CONF = HOME / ".config/hoopoe"
SHARE = HOME / ".local/share/hoopoe"
LOGS = HOME / "Library/Logs/Hoopoe"
SETTINGS = CONF / "settings.json"
SERVER_INFO = CONF / "server.json"
SRC = SHARE / "src"

INDEX_CONF_DIR = CONF / "index"
INDEX_SHARE = SHARE / "index"
READ_ROOT = INDEX_SHARE / "read-index"
INDEX_LOG = LOGS / "index.log"

# The earlier names, newest first: (lower-case name, Name) for Hodhod (0.28–0.32) and Ibid. (until 0.27).
EARLIER = (("hodhod", "Hodhod"), ("ibid", "Ibid"))
# corpus-query (until 0.22)
OLD_INDEX_CONF_DIR = HOME / ".config/corpus-query"
OLD_INDEX_SHARE = HOME / ".local/share/corpus-query"
OLD_INDEX_LOG = HOME / "Library/Logs/corpus-query.log"

DATA_DIR = "~/Library/Application Support/Hoopoe"
SYNC_DIR = "~/Library/Mobile Documents/com~apple~CloudDocs/Hoopoe"
OLD_DATA_DIRS = ("~/Library/Application Support/Research Companion", "~/Library/Application Support/Ibid",
                 "~/Library/Application Support/Hodhod")
OLD_SYNC_DIRS = ("~/Library/Mobile Documents/com~apple~CloudDocs/Research Companion",
                 "~/Library/Mobile Documents/com~apple~CloudDocs/Ibid", "~/Library/Mobile Documents/com~apple~CloudDocs/Hodhod")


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

    # The folders under each earlier name (Hodhod's, then Ibid.'s): settings, the index's copy and the server's
    # source, the logs. A folder already moved is a link now, and is left alone.
    for low, Name in EARLIER:
        conf, share, logs = HOME / f".config/{low}", HOME / f".local/share/{low}", HOME / f"Library/Logs/{Name}"
        note("Settings", conf, CONF, move(conf, CONF))
        for sub in ("index", "src", "zotero-mcp-read-config.json"):
            note(f"{sub}", share / sub, SHARE / sub, move(share / sub, SHARE / sub))
        note("Logs", logs, LOGS, move(logs, LOGS))
        old_log = HOME / f"Library/Logs/{Name}-server.log"
        note("Server log", old_log, LOGS.parent / "Hoopoe-server.log", move(old_log, LOGS.parent / "Hoopoe-server.log"))
        out.extend(_retire_venv(share / "venv", Name))
    note("Index settings", OLD_INDEX_CONF_DIR, INDEX_CONF_DIR, move(OLD_INDEX_CONF_DIR, INDEX_CONF_DIR))
    note("Index read copy", OLD_INDEX_SHARE, INDEX_SHARE, move(OLD_INDEX_SHARE, INDEX_SHARE))
    note("Index log", OLD_INDEX_LOG, INDEX_LOG, move(OLD_INDEX_LOG, INDEX_LOG))
    # Settings in index.conf that name the old folders.
    conf = INDEX_CONF_DIR / "index.conf"
    if conf.is_file():
        text = conf.read_text(encoding="utf-8", errors="replace")
        new_text = (text.replace(str(OLD_INDEX_LOG), str(INDEX_LOG)).replace("$HOME/Library/Logs/corpus-query.log", str(INDEX_LOG))
                    .replace(str(OLD_INDEX_CONF_DIR), str(INDEX_CONF_DIR)).replace("$HOME/.config/corpus-query", str(INDEX_CONF_DIR)))
        for low, Name in EARLIER:   # the earlier names, written out or with $HOME
            new_text = (new_text.replace(str(HOME / f"Library/Logs/{Name}"), str(LOGS)).replace(f"$HOME/Library/Logs/{Name}", str(LOGS))
                        .replace(str(HOME / f".config/{low}"), str(CONF)).replace(f"$HOME/.config/{low}", str(CONF))
                        .replace(str(HOME / f".local/share/{low}"), str(SHARE)).replace(f"$HOME/.local/share/{low}", str(SHARE)))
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
            # (Several earlier names can be pending at once: a Mac that never tagged since Ibid. has both.)
            if s.get("notext_tag") in ("ibid_notext", "hodhod_notext"):
                pending = [t for t in (s.get("notext_tag_prev") or "").split(",") if t] + [s["notext_tag"]]
                s["notext_tag"], s["notext_tag_prev"] = "hoopoe_notext", ",".join(dict.fromkeys(pending))
                out.append(f"Zotero tag: {' and '.join(dict.fromkeys(pending))} become hoopoe_notext at the next tagging")
                changed = True
            # Other settings naming an earlier name's folders (tool paths, the index's folders).
            for k, v in list(s.items()):
                for low, Name in EARLIER:
                    if isinstance(v, str) and any(o in v for o in (f"/.config/{low}", f"/.local/share/{low}", f"/Library/Logs/{Name}")):
                        v = s[k] = (v.replace(f"/.config/{low}", "/.config/hoopoe").replace(f"/.local/share/{low}", "/.local/share/hoopoe")
                                    .replace(f"/Library/Logs/{Name}", "/Library/Logs/Hoopoe"))
                        changed = True
            if changed:
                SETTINGS.write_text(json.dumps(s, indent=2), encoding="utf-8")
    return out


def _retire_venv(old: Path, Name: str) -> list[str]:
    """An earlier name's Python environment (~/.local/share/hodhod/venv, ~/.local/share/ibid/venv), removed once
    Hoopoe runs from its own and nothing runs from the old one (an update from an earlier version runs its last steps
    from it)."""
    if not old.is_dir() or old.is_symlink() or str(old) in sys.prefix:
        return []
    try:
        busy = subprocess.run(["pgrep", "-f", str(old)], capture_output=True).returncode == 0
    except OSError:
        busy = True
    if busy:
        return []
    shutil.rmtree(old, ignore_errors=True)
    return [f"{Name}'s old Python environment removed ({old})"]
