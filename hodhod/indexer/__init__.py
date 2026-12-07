"""Hodhod's index: the Zotero full-text index (zotero-mcp, Ollama, optional OCR), the Obsidian notes index, the
websites index, and their versions (snapshots, and the copy Hodhod searches).

This was a separate bash tool, corpus-query, until Hodhod 0.22; it is Hodhod's own Python now, run as
`hodhod index …`, `hodhod snapshot …`, `hodhod notes …`, `hodhod web …`, `hodhod search …`, `hodhod scope …`, `hodhod tags …`
(and, for Hodhod's server, `python -m hodhod.indexer …`). Its files and settings are where corpus-query kept them
(see paths.py), in the same formats, so an index built by corpus-query carries on unchanged.

Progress for the app: with CQ_JSON=1, lines "@@CQ {json}" (stage, status, message, counts) among the text output.
"""
from __future__ import annotations

import json
import os
import shutil
import subprocess
import sys
import time
from pathlib import Path

from .. import paths

from .. import __version__ as VERSION   # the index is versioned with Hodhod.
HOME = Path.home()
ZMCP_DIR = HOME / ".config/zotero-mcp"
ZMCP_CONF = ZMCP_DIR / "config.json"
SNAP_META = ZMCP_DIR / "snapshot.json"


def prepare_env() -> None:
    """For a run of the index's commands: the tools' folders on PATH, and zotero-mcp in local mode. zotero-mcp
    reads Zotero's own database only in local mode; a Terminal with `export ZOTERO_LOCAL=true` in ~/.zshrc had it,
    but Hodhod's app and its scheduled runs don't read ~/.zshrc, so it's set here."""
    os.environ["ZOTERO_LOCAL"] = "true"
    have = os.environ.get("PATH", "").split(":")
    os.environ["PATH"] = ":".join(dict.fromkeys(["/opt/homebrew/bin", "/usr/local/bin", str(HOME / ".local/bin"), *have,
                                                 "/usr/bin", "/bin", "/usr/sbin", "/sbin"]))

def conf_dir() -> Path:
    return paths.index_conf_dir()


def read_root() -> Path:
    return paths.read_root()


def prog() -> str:
    """How the commands are named in messages: hodhod (CQ_PROG, set by Hodhod)."""
    return os.environ.get("CQ_PROG") or "hodhod"


def ev(stage: str, status: str, message: str = "", **extra) -> None:
    """A progress event for Hodhod's server (CQ_JSON=1)."""
    if os.environ.get("CQ_JSON") == "1":
        print("@@CQ " + json.dumps({"stage": stage, "status": status, "message": message, **extra}), flush=True)


def say(msg: str) -> None:
    """A line of the log, with its time."""
    print(f"{time.strftime('%F %T')} {msg}", flush=True)


def pretty(p) -> str:
    s = str(p)
    return "~" + s[len(str(HOME)):] if s.startswith(str(HOME)) else s


def busy(pattern: str = "zotero-mcp update-db") -> bool:
    """A process whose command line matches `pattern` (pgrep -f) is running, other than this one."""
    try:
        out = subprocess.run(["pgrep", "-f", pattern], capture_output=True, text=True).stdout.split()
    except OSError:
        return False
    return any(int(x) != os.getpid() for x in out if x.isdigit())


def zmcp_command() -> list[str] | None:
    """zotero-mcp, as a command: the installed one, else run through this Python (which has its packages)."""
    zm = shutil.which("zotero-mcp")
    if zm:
        return [zm]
    try:
        import zotero_mcp  # noqa: F401
        return [sys.executable, "-m", "zotero_mcp.cli"]
    except ImportError:
        return None


def run(cmd: list[str], **kw) -> subprocess.CompletedProcess:
    return subprocess.run(cmd, capture_output=True, text=True, **kw)
