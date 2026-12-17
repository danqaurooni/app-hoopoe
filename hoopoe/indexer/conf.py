"""The index's settings: index.conf, shell assignments (KEY=value, a path under the home folder as "$HOME"/…), the
format corpus-query wrote, so the file carries over; and zotero-mcp's own config.json, kept in step with them."""
from __future__ import annotations

import json
import os
import shlex
import subprocess
from pathlib import Path

from . import HOME, ZMCP_CONF, conf_dir, pretty

KEYS = ["PDF_DIR", "EMBED_MODEL", "COVERAGE", "PDF_MAX_PAGES", "MAX_CHUNKS", "WHOLE_TEXT", "COMPACT", "COMPACT_SHARE", "COMPACT_GB", "NOTES_ENABLED", "VAULT_DIR",
        "NOTES_EXCLUDE", "WEB_DOMAINS", "WEB_MAX_PAGES", "OCR_ENABLED", "OCR_ENGINE", "OCR_LANGS", "MISREAD_BELOW", "BACKUP_ENABLED", "BACKUP_DIR",
        "SCHEDULE", "RUN_WEEKDAY", "RUN_HOUR", "RUN_MINUTE", "RUN_AT_LOGIN", "STATE_DIR", "LOG_FILE"]

DESCRIBE = {
    "PDF_DIR": "Folder holding the Zotero PDFs",
    "EMBED_MODEL": "Ollama embedding model (changing it needs a rebuild)",
    "COVERAGE": "How much of each document is indexed: whole, first20 or custom",
    "PDF_MAX_PAGES": "Max pages extracted per PDF",
    "MAX_CHUNKS": "Max passages indexed per item",
    "WHOLE_TEXT": "Where Zotero's own text of a file stops early (its characters-per-file limit), read the whole file: yes or no",
    "COMPACT": "After an update, compact the index when deleted passages take enough room (no re-embedding): yes or no",
    "COMPACT_SHARE": "Compact when dead passages are at least this share of the index (in %)",
    "COMPACT_GB": "and take at least this much room (in GB)",
    "NOTES_ENABLED": "Index the Obsidian notes too: yes or no (Hoopoe sets it from the vaults ticked)",
    "VAULT_DIR": "Vault folders, joined by | (Hoopoe sets them from the vaults ticked)",
    "NOTES_EXCLUDE": "Vault folders to skip, comma-separated",
    "WEB_DOMAINS": "Websites to index, separated by ;",
    "WEB_MAX_PAGES": "At most this many pages per website",
    "OCR_ENABLED": "OCR scanned PDFs before indexing (hidden folders are skipped): yes or no",
    "OCR_ENGINE": "OCR engine: apple (the Mac's own, Vision; better for English and other Latin scripts) or tesseract",
    "OCR_LANGS": "OCR languages (Tesseract codes, joined by +)",
    "MISREAD_BELOW": "A PDF whose indexed text scores below this share of words read (in %) counts as misread and is read again, the better of two readings",
    "BACKUP_ENABLED": "Keep a copy of each original before OCR changes it: yes or no",
    "BACKUP_DIR": "Where originals are copied before OCR",
    "SCHEDULE": "The old tool's own schedule (kept manual: Hoopoe's Repeat replaces it)",
    "RUN_WEEKDAY": "(old schedule) weekday", "RUN_HOUR": "(old schedule) hour", "RUN_MINUTE": "(old schedule) minute",
    "RUN_AT_LOGIN": "(old schedule) at login",
    "STATE_DIR": "Where OCR progress lists and the lock are kept",
    "LOG_FILE": "Log file for scheduled runs",
}


def path() -> Path:
    return conf_dir() / "index.conf"


def _read_file(p: Path) -> dict:
    """Every assignment in a settings file, read by bash itself (so any quoting it wrote is understood exactly)."""
    if not p.exists():
        return {}
    script = 'source "$1" >/dev/null 2>&1; shift; for k in "$@"; do printf "%s\\0%s\\0" "$k" "${!k-}"; done'
    r = subprocess.run(["bash", "-c", script, "_", str(p), *KEYS], capture_output=True, text=True,
                       env={"HOME": str(HOME), "PATH": "/usr/bin:/bin"}, timeout=20)
    parts = r.stdout.split("\0")
    return {parts[i]: parts[i + 1] for i in range(0, len(parts) - 1, 2) if parts[i + 1] != ""}


def _detect_pdf_dir() -> str:
    for prefs in sorted((HOME / "Library/Application Support/Zotero/Profiles").glob("*/prefs.js")):
        try:
            import re
            m = re.search(r'"extensions\.zotero\.baseAttachmentPath",\s*"([^"]*)"', prefs.read_text(errors="replace"))
            if m and Path(m.group(1)).is_dir():
                return m.group(1)
        except OSError:
            pass
        break
    return str(HOME / "Zotero/storage")


def _detect_vault() -> str:
    try:
        v = json.loads((HOME / "Library/Application Support/obsidian/obsidian.json").read_text()).get("vaults", {})
    except (OSError, ValueError):
        return ""
    found = [x.get("path") for x in v.values() if x.get("open")] or [x.get("path") for x in v.values()]
    return found[0] if found else ""


def load() -> dict:
    """The settings, with the defaults for any not set (as corpus-query's load_conf)."""
    c = _read_file(path())
    d = dict(c)
    d.setdefault("PDF_DIR", _detect_pdf_dir())
    for k, v in {"EMBED_MODEL": "bge-m3", "COVERAGE": "whole", "PDF_MAX_PAGES": "2000", "MAX_CHUNKS": "2000",
                 "WHOLE_TEXT": "yes", "COMPACT": "yes", "COMPACT_SHARE": "15", "COMPACT_GB": "1", "NOTES_ENABLED": "no", "NOTES_EXCLUDE": ".obsidian,.trash,Templates,templates",
                 "WEB_DOMAINS": "", "WEB_MAX_PAGES": "5000", "OCR_ENABLED": "yes", "OCR_ENGINE": "apple", "OCR_LANGS": "eng", "MISREAD_BELOW": "92",
                 "BACKUP_ENABLED": "yes", "BACKUP_DIR": str(HOME / "ZoteroOCRBackup"), "SCHEDULE": "manual",
                 "RUN_WEEKDAY": "0", "RUN_HOUR": "12", "RUN_MINUTE": "0", "RUN_AT_LOGIN": "yes",
                 "LOG_FILE": str(paths_log())}.items():
        d.setdefault(k, v)
    if "VAULT_DIR" not in d:
        d["VAULT_DIR"] = _detect_vault()
    if "STATE_DIR" not in d:
        st = conf_dir() / "ocr"
        old = HOME / ".config/zotero-ocr"   # earlier versions
        d["STATE_DIR"] = str(old if not st.is_dir() and old.is_dir() else st)
    return d


def paths_log() -> Path:
    from .. import paths
    return paths.INDEX_LOG


def save(values: dict) -> None:
    """index.conf, in the format corpus-query wrote (bash can read it, and so can an older copy of the tool)."""
    p = path()
    p.parent.mkdir(parents=True, exist_ok=True)
    lines = ["# Hoopoe's index settings. Change with: hoopoe index set KEY VALUE"]
    for k in KEYS:
        v = str(values.get(k, ""))
        if v.startswith(str(HOME)):
            lines.append(f'{k}="$HOME"{shlex.quote(v[len(str(HOME)):])}' if v != str(HOME) else f'{k}="$HOME"')
        else:
            lines.append(f"{k}={shlex.quote(v)}")
    tmp = p.with_suffix(".conf.tmp")
    tmp.write_text("\n".join(lines) + "\n", encoding="utf-8")
    os.replace(tmp, p)


def show(values: dict) -> str:
    out = [f"Settings ({pretty(path())}):"]
    for k in KEYS:
        out.append(f"  {k:<16} {pretty(values.get(k, ''))}")
        out.append(f"  {'':<16}   {DESCRIBE.get(k, '')}")
    return "\n".join(out)


def apply_coverage(values: dict) -> None:
    if values.get("COVERAGE") == "whole":
        values["PDF_MAX_PAGES"], values["MAX_CHUNKS"] = "2000", "2000"
    elif values.get("COVERAGE") == "first20":
        values["PDF_MAX_PAGES"], values["MAX_CHUNKS"] = "50", "100"


def apply_zmcp(values: dict) -> str:
    """zotero-mcp's config.json in step with the settings (Ollama, the model, chunking, the limits). "CHANGED" if
    an existing config changed (the index then needs a rebuild to follow), "OK" otherwise."""
    p = ZMCP_CONF
    p.parent.mkdir(parents=True, exist_ok=True)
    existed = p.exists()
    try:
        c = json.loads(p.read_text()) if existed else {}
    except ValueError as e:
        raise RuntimeError(f"{p} is not valid JSON ({e}). Fix it first; nothing was changed.")
    s = c.setdefault("semantic_search", {})
    ec, ex, ch = s.setdefault("embedding_config", {}), s.setdefault("extraction", {}), s.setdefault("chunking", {})
    before = (s.get("embedding_model"), ec.get("model_name"), ch.get("enabled"), ex.get("pdf_max_pages"), ch.get("max_chunks_per_item"))
    s["embedding_model"] = "ollama"
    ec["model_name"] = values["EMBED_MODEL"]
    ec.setdefault("timeout", 600)
    ec.setdefault("request_batch_size", 32)
    ex["pdf_max_pages"] = int(values["PDF_MAX_PAGES"])
    ch["enabled"] = True
    ch.setdefault("chunk_size", 1500)
    ch.setdefault("overlap", 200)
    ch["max_chunks_per_item"] = int(values["MAX_CHUNKS"])
    after = (s["embedding_model"], ec["model_name"], ch["enabled"], ex["pdf_max_pages"], ch["max_chunks_per_item"])
    tmp = p.with_suffix(".json.tmp")
    tmp.write_text(json.dumps(c, indent=2))
    os.replace(tmp, p)
    return "CHANGED" if existed and before != after else "OK"


def set_key(key: str, value: str) -> tuple[bool, str]:
    """`hoopoe index set KEY VALUE`: (worked, what to say)."""
    if key not in KEYS:
        return False, f"Unknown key: {key}\n" + show(load())
    v = load()
    value = os.path.expanduser(value) if value.startswith("~") else value
    v[key] = value
    msgs = [f"{key} = {pretty(value)}"]
    if key == "COVERAGE":
        apply_coverage(v)
    save(v)
    if key in ("COVERAGE", "EMBED_MODEL", "PDF_MAX_PAGES", "MAX_CHUNKS"):
        try:
            apply_zmcp(v)
            msgs.append("zotero-mcp config updated. Existing passages keep the old settings until: hoopoe index rebuild")
        except RuntimeError as e:
            msgs.append(str(e))
    elif key == "PDF_DIR" and not Path(value).is_dir():
        msgs.append(f"Warning: folder does not exist: {value}")
    elif key == "VAULT_DIR":
        msgs += [f"Warning: folder does not exist: {x}" for x in value.split("|") if x and not Path(x).is_dir()]
    elif key == "NOTES_ENABLED" and value == "yes":
        msgs.append("Notes are indexed with the next update (or now: hoopoe notes update).")
    return True, "\n".join(msgs)
