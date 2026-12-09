"""Settings: ~/.config/hodhod/settings.json (created with defaults on first run).

The app was called Research Companion before 0.3: an existing ~/.config/research-companion/settings.json
is copied over once, so its folders (and your conversations, workspaces and memory) carry on unchanged.
"""
from __future__ import annotations

import json
import os
import shutil
from pathlib import Path

SETTINGS_PATH = Path.home() / ".config" / "hodhod" / "settings.json"
OLD_SETTINGS = Path.home() / ".config" / "research-companion" / "settings.json"

DEFAULTS: dict = {
    # Local, per-Mac: the SQLite cache (rebuilt from the records at any time).
    "data_dir": "~/Library/Application Support/Hodhod",
    # Synced: one immutable JSON file per change. Set the folder to "Keep Downloaded".
    "sync_dir": "~/Library/Mobile Documents/com~apple~CloudDocs/Hodhod",
    "zotero_mcp_config": "~/.config/zotero-mcp/config.json",
    "zotero_cli": "~/.local/bin/zotero-cli",
    # Empty: use the `claude` command found on PATH (your signed-in Claude Code).
    "claude_cli": "",
    # Empty: Claude Code's default model.
    "model": "",
    "port": 8765,
    # Per depth level: maximum library searches and maximum engine turns.
    "depth": {
        "fast": {"searches": 3, "max_turns": 8},
        "standard": {"searches": 6, "max_turns": 16},
        "deep": {"searches": 15, "max_turns": 40},
    },
    # How many earlier messages of the conversation are given to each new turn.
    "history_messages": 8,
    # Conversation titles: a short topic (up to three words), revised after every answer.
    "auto_titles": True,
    "title_model": "haiku",
    # Interface accent color.
    "accent": "#2f6fed",
    # The app icon: tile color ("accent" follows the accent color) and the font of its wordmark.
    "icon_style": "head",       # the app icon: the hoopoe's head (B) or its crest alone (A)
    "split_tips": True,         # the crest's tips fork into a second curl: in the icon, the opener and the corner crest
    "background": "crest",      # behind the conversation: the crest, faint, in the lower right corner; or plain
    "crest_size": "largest",    # that crest's size: large, larger or largest
    "palette": "grey",          # the theme: grey (with blue), patina or sand (Settings → Appearance)
    "question_style": "filled", # your questions' bubbles: filled with the accent, or tinted with it
    "icon_color": "#7a2a24",
    "icon_font": "serif",
    # Drafting a voice profile: library searches per round; when they run out, the app asks whether to go on.
    "voice_searches": 40,
    "show_options": False,
    "notext_tag": "hodhod_notext",
    "claude_token_at": 0,
    "notext_tag_prev": None,
    "comment_words": 200,      # about how many words Hodhod's answer to a margin comment has (Settings → Commentary)
    "comment_guide": "",       # what the researcher wants from those answers ("" : the built-in guidance)
    "notice_position": "top-right",
    "rerank": False,          # rerank semantic search results (Settings → Index → Model)
    "rerank_model": "Qwen/Qwen3-Reranker-4B",   # any Hugging Face cross-encoder, or a Qwen3 reranker
    # The Obsidian vault, by the name Obsidian knows it by (reached through Obsidian's command line); "" = its active vault.
    "vault_name": "",
}


def _expand(v):
    return str(Path(os.path.expanduser(v))) if isinstance(v, str) and v.startswith("~") else v


class Settings:
    def __init__(self, path: Path = SETTINGS_PATH):
        self.path = path
        data = {}
        if path == SETTINGS_PATH and not path.exists() and OLD_SETTINGS.exists():
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(OLD_SETTINGS.read_text(encoding="utf-8"), encoding="utf-8")
        if path.exists():
            data = json.loads(path.read_text(encoding="utf-8"))
        else:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(json.dumps(DEFAULTS, indent=2), encoding="utf-8")
        merged = json.loads(json.dumps(DEFAULTS))
        for k, v in data.items():
            if isinstance(v, dict) and isinstance(merged.get(k), dict):
                merged[k].update(v)
            else:
                merged[k] = v
        self.raw = merged

    def save(self, **changes) -> None:
        data = json.loads(self.path.read_text(encoding="utf-8")) if self.path.exists() else {}
        data.update(changes)
        self.path.write_text(json.dumps(data, indent=2, ensure_ascii=False), encoding="utf-8")
        self.raw.update(changes)

    def __getitem__(self, key):
        return _expand(self.raw[key])

    def get(self, key, default=None):
        return _expand(self.raw.get(key, default))

    @property
    def claude_cli(self) -> str | None:
        return self["claude_cli"] or shutil.which("claude") or None

    def tool_path(self, key: str) -> str:
        """A command path from settings, falling back to PATH."""
        p = self[key]
        if p and Path(p).exists():
            return p
        found = shutil.which(Path(p).name)
        return found or p
