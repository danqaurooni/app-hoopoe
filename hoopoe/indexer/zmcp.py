"""zotero-mcp's index, read and changed directly: items to clear so they're read again, the items whose text
extraction failed, those with no text at all, and the index's counts. Run in Hoopoe's own Python, which has
zotero-mcp's packages (install.sh links them in), so these are the very versions that built the index."""
from __future__ import annotations

import json
import os
import subprocess
import sys
import unicodedata
from pathlib import Path

from . import ZMCP_CONF, busy, conf_dir


class Busy(RuntimeError):
    pass


def _client():
    from zotero_mcp.chroma_client import create_chroma_client
    from zotero_mcp.config import resolve_chroma_dir
    try:
        cfg = json.loads(ZMCP_CONF.read_text()).get("semantic_search", {})
    except (OSError, ValueError):
        cfg = {}
    try:
        return create_chroma_client(str(ZMCP_CONF), persist_directory=str(resolve_chroma_dir(cfg.get("persist_directory"))))
    except TypeError:   # zotero-mcp before 0.15.2 takes the folder from the config file only
        return create_chroma_client(str(ZMCP_CONF))


def _guard(writing: bool = True):
    if writing and busy("zotero-mcp update-db"):
        raise Busy("An index update is running; try again when it finishes.")


def _item(i: str, m: dict | None) -> str:
    m = m or {}
    return m.get("parent_item_key") or m.get("item_key") or i.split("#")[0]


def _reset(client, keys) -> None:
    for k in keys:
        client.delete_item_chunks(k)
        try:
            client.delete_documents([k])
        except Exception:
            pass


def failed_keys(client=None) -> list[str]:
    client = client or _client()
    res = client.collection.get(where={"has_fulltext": "failed"}, include=["metadatas"])
    return sorted({_item(i, m) for i, m in zip(res.get("ids") or [], res.get("metadatas") or [])})


def count_failed() -> int:
    return len(failed_keys())


def notext_keys() -> list[str]:
    """Items the index has no text for: their extraction failed, or they have no PDF or EPUB at all (Hoopoe tags them
    hoopoe_notext in Zotero)."""
    client = _client()
    keys = set(failed_keys(client))
    res = client.collection.get(where={"has_fulltext": False}, include=["metadatas"])
    keys |= {_item(i, m) for i, m in zip(res.get("ids") or [], res.get("metadatas") or [])}
    return sorted(keys)


def list_failed() -> list[tuple[str, str]]:
    keys = failed_keys()
    info = {}
    try:
        from zotero_mcp.local_db import LocalZoteroReader
        with LocalZoteroReader() as reader:
            info = reader.get_items_by_keys(keys)
    except Exception:
        pass
    out = []
    for k in keys:
        it = info.get(k) or {}
        data = it.get("data", it)
        out.append((k, (data.get("title") or "")[:90]))
    return out


def textless_report() -> list[str]:
    """Each item whose file gave no text, in full: who, when, what, and its key (0.42.8: the index tool names five,
    cut short, and "... and 14 more")."""
    keys = failed_keys()
    if not keys:
        return []
    info = {}
    try:
        from zotero_mcp.local_db import LocalZoteroReader
        with LocalZoteroReader() as reader:
            info = reader.get_items_by_keys(keys)
    except Exception:
        pass
    from ..library import item_summary
    lines = [f"{len(keys)} item(s) whose file gave no text (a scan not yet OCR'd, a damaged or protected file): "
             "found by title and details only. Replacing the file, or ticking “retry the items that gave no text” before Update Index, reads them again:"]
    for k in keys:
        s = item_summary(info.get(k) or {})
        who = " ".join(x for x in (s["authors"], s["year"]) if x and x != "Anon.")
        lines.append(f"  {who + ', ' if who else ''}{s['title'] or '(untitled)'} [{k}]")
    return lines


def reset_failed() -> int:
    _guard()
    client = _client()
    keys = failed_keys(client)
    _reset(client, keys)
    return len(keys)


def reset_partial() -> int:
    """Items with a file Zotero indexed only in part, cleared once so the update reads them whole, then remembered,
    so not again and again."""
    _guard()
    done_path = conf_dir() / "whole.done"
    done = set(done_path.read_text().split()) if done_path.exists() else set()
    p = subprocess.run([sys.executable, "-m", "hoopoe.indexer.whole_text", "partial-keys"], capture_output=True, text=True)
    if p.returncode != 0:
        raise RuntimeError(p.stderr.strip()[-300:] or "partial-keys failed")
    keys = sorted(set(p.stdout.split()) - done)
    if keys:
        _reset(_client(), keys)
        try:
            from zotero_mcp import fulltext_cache
            fulltext_cache.evict_many(keys, str(ZMCP_CONF))
        except Exception:
            pass
    done_path.parent.mkdir(parents=True, exist_ok=True)
    done_path.write_text("\n".join(sorted(done | set(keys))))
    return len(keys)


def reset_files(files: list[str]) -> tuple[int, int, int]:
    """Clear the items whose attached files are `files` (changed since the last update), so they're read again.
    Returns (items cleared, files found attached, files given)."""
    _guard()
    norm = lambda p: unicodedata.normalize("NFC", os.path.realpath(p))
    wanted = {norm(f) for f in files if f.strip()}
    if not wanted:
        return 0, 0, 0
    from zotero_mcp.local_db import LocalZoteroReader
    keys, found = set(), set()
    with LocalZoteroReader() as reader:
        for it in reader.get_items_with_text(include_fulltext=False):
            for att_key, zpath, _ctype in reader.get_fulltext_meta_for_item(it.item_id):
                try:
                    p = reader._resolve_attachment_path(att_key, zpath)
                except Exception:
                    p = None
                if p is not None and norm(str(p)) in wanted:
                    keys.add(it.key)
                    found.add(norm(str(p)))
    _reset(_client(), sorted(keys))
    return len(keys), len(found), len(wanted)


def stats() -> dict:
    res = _client().collection.get(include=["metadatas"])
    items, failed = set(), set()
    for i, m in zip(res.get("ids") or [], res.get("metadatas") or []):
        k = _item(i, m)
        items.add(k)
        if (m or {}).get("has_fulltext") == "failed":
            failed.add(k)
    return {"passages": len(res.get("ids") or []), "items": len(items), "failed": len(failed)}


def db_status() -> dict:
    """zotero-mcp db-status, as lines Key: value."""
    from . import zmcp_command
    cmd = zmcp_command()
    if not cmd:
        return {}
    p = subprocess.run([*cmd, "db-status"], capture_output=True, text=True, timeout=120)
    out = {}
    for line in p.stdout.splitlines():
        if ":" in line:
            k, v = line.split(":", 1)
            out[k.strip()] = v.strip()
    return out


def update(args: list[str], whole: bool) -> int:
    """zotero-mcp update-db ARGS, through whole_text when WHOLE_TEXT=yes; its output goes straight to ours."""
    from . import zmcp_command
    env = {**os.environ, "ZOTERO_LOCAL": "true", "HOOPOE_WHOLE": "1" if whole else "0"}
    # Through Hoopoe's wrapper wherever this Python has zotero-mcp: it reads books whole (if asked) and stops
    # zotero-mcp re-processing items that have no text in every update (whole_text.patch_gaps).
    import importlib.util
    if whole or importlib.util.find_spec("zotero_mcp"):
        cmd = [sys.executable, "-m", "hoopoe.indexer.whole_text", "zotero-mcp", "update-db", *args]
    else:
        base = zmcp_command()
        if not base:
            print("zotero-mcp isn't installed. Run: hoopoe index setup", flush=True)
            return 1
        cmd = [*base, "update-db", *args]
    return subprocess.call(cmd, env=env)
