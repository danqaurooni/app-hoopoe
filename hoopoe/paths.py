"""Where Hoopoe keeps things on a Mac.

    settings              ~/.config/hoopoe/settings.json
    index settings        ~/.config/hoopoe/index
    index read copy       ~/.local/share/hoopoe/index/read-index
    server's own Python   ~/.local/share/hoopoe/venv, src
    conversations cache   ~/Library/Application Support/Hoopoe
    synced records        ~/Library/Mobile Documents/com~apple~CloudDocs/Hoopoe
    logs                  ~/Library/Logs/Hoopoe

The zotero-mcp index itself (~/.config/zotero-mcp) belongs to zotero-mcp and keeps its name.
"""
from __future__ import annotations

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

DATA_DIR = "~/Library/Application Support/Hoopoe"
SYNC_DIR = "~/Library/Mobile Documents/com~apple~CloudDocs/Hoopoe"


def index_conf_dir() -> Path:
    return INDEX_CONF_DIR


def read_root() -> Path:
    return READ_ROOT
