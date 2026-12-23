"""Compact the index: rebuild it from its own files, leaving out the passages it deleted, with no re-embedding.

ChromaDB's vector index never gives back the room of a deleted passage. Every re-read item is deleted and written
again, so the index grows with dead passages: on the researcher's Mac (Dec 14) 623,188 of the 1,635,739 vectors ever added were
dead, about 2.6 GB. zotero-mcp's own repair (index_repair.repair_index, made for damaged indexes) reads the index's
files directly and writes the live passages, with their vectors, into a fresh index, which it swaps in; Hoopoe runs
it, frees the old index, and refreshes its own copy.

    compact(when_worth=True)   only if the dead passages are worth it (after an update); False: whatever their share
                               (Compact). Before it starts, the free space is checked: short, it says so.
"""
from __future__ import annotations

import json
import os
import pickle
import re
import shutil
from pathlib import Path

from . import ZMCP_CONF, ZMCP_DIR, busy, conf_dir, ev, say

# Worth compacting: at least this share of the vectors dead, and at least this much room to win (the defaults of
# COMPACT_SHARE and COMPACT_GB, Settings → Corpus → Upkeep).
SHARE, BYTES = 0.15, 1 << 30


def thresholds() -> tuple[float, int]:
    """(share, bytes) from the settings: COMPACT_SHARE in %, COMPACT_GB in GB; the defaults where unset or not numbers."""
    from . import conf
    c = conf.load()
    try:
        share = min(max(float(c.get("COMPACT_SHARE") or 15), 1.0), 90.0) / 100
    except ValueError:
        share = SHARE
    try:
        size = int(min(max(float(c.get("COMPACT_GB") or 1), 0.1), 100.0) * (1 << 30))
    except ValueError:
        size = BYTES
    return share, size


class _Any:
    def __init__(self, *a, **k):
        pass

    def __setstate__(self, state):
        self.__dict__.update(state if isinstance(state, dict) else {"state": state})


class _Loose(pickle.Unpickler):
    """Reads ChromaDB's index_metadata.pickle without needing ChromaDB's classes."""
    def find_class(self, module, name):
        try:
            return super().find_class(module, name)
        except Exception:
            return _Any


def index_dir() -> Path:
    try:
        d = json.loads(ZMCP_CONF.read_text()).get("semantic_search", {}).get("persist_directory")
    except (OSError, ValueError):
        d = None
    return Path(os.path.expanduser(d)) if d else ZMCP_DIR / "chroma_db"


def waste() -> dict | None:
    """The vector index's dead passages: {added, live, dead, share, bytes, size}; None if it can't be read."""
    root = index_dir()
    best = None
    for meta in root.glob("*/index_metadata.pickle"):
        try:
            with open(meta, "rb") as f:
                d = _Loose(f).load()
            d = d.__dict__ if hasattr(d, "__dict__") else d
            added, live = int(d.get("total_elements_added") or 0), len(d.get("id_to_label") or {})
        except Exception:
            continue
        data = meta.parent / "data_level0.bin"
        per = data.stat().st_size / added if added and data.exists() else 0
        w = {"added": added, "live": live, "dead": max(0, added - live)}
        w["share"] = w["dead"] / added if added else 0.0
        w["bytes"] = int(w["dead"] * per)
        if best is None or w["added"] > best["added"]:
            best = w
    if best is not None:
        best["size"] = sum(p.stat().st_size for p in root.rglob("*") if p.is_file())
    return best


def _gb(n: int) -> str:
    return f"{n / 1e9:.1f} GB"


def compact(when_worth: bool = True, publish: bool = True) -> int:
    """0: compacted, or nothing worth doing; 1: not done (the reason is said, and sent as a warning)."""
    if busy("zotero-mcp update-db"):
        say("An index update is running; compact when it has finished.")
        ev("compact", "warning", "Not compacted: an index update is running")
        return 1
    w = waste()
    if w is None:
        ev("compact", "skipped", "No vector index to compact")
        return 0
    share, size = thresholds()
    if when_worth and (w["share"] < share or w["bytes"] < size):
        say(f"Compacting isn't worth it yet: {w['dead']:,} dead passages, {_gb(w['bytes'])}")
        ev("compact", "skipped", f"Not needed: {_gb(w['bytes'])} to win", dead=w["dead"])
        return 0
    root = index_dir()
    for left in root.parent.glob(root.name + ".repair-*"):   # a build a stopped compaction left
        if left.is_dir():
            shutil.rmtree(left, ignore_errors=True)
    say(f"Compacting the Corpus: {w['dead']:,} of {w['added']:,} passages are dead, about {_gb(w['bytes'])}")
    ev("compact", "start", f"Compacting: {_gb(w['bytes'])} of dead passages", dead=w["dead"])
    try:
        from zotero_mcp.index_repair import RepairError, repair_index
        from zotero_mcp.semantic_search import _acquire_update_lock, _update_lock_path
    except Exception as e:
        ev("compact", "warning", f"Not compacted: this zotero-mcp can't rebuild an index in place ({e})")
        return 1

    def progress(msg: str):
        say(msg.strip())
        if m := re.search(r"(\d+)/(\d+) items checked", msg):
            ev("compact", "progress", f"{m.group(1)} of {m.group(2)} items", done=int(m.group(1)), total=int(m.group(2)))

    try:
        with _acquire_update_lock(_update_lock_path()) as acquired:
            if not acquired:
                ev("compact", "warning", "Not compacted: an index update is running")
                return 1
            report = repair_index(str(ZMCP_CONF) if ZMCP_CONF.exists() else None, progress=progress)
    except RepairError as e:
        msg = str(e)
        if m := re.search(r"needs about ([\d.]+ GB) and ([\d.]+ GB) is free", msg):
            msg = f"Not compacted: it needs about {m.group(1)} of free space, and {m.group(2)} is free. The index is as it was"
        else:
            msg = f"Not compacted: {msg}"
        say(f"WARNING: {msg}")
        ev("compact", "warning", msg)
        return 1
    except Exception as e:
        say(f"WARNING: compacting failed ({type(e).__name__}: {e}); the Corpus is as it was")
        ev("compact", "warning", f"Compacting failed: {e}; the Corpus is as it was")
        return 1
    # The old index, kept by the repair under <dir>.broken-<time>: the room this was for.
    if report.broken_directory:
        shutil.rmtree(report.broken_directory, ignore_errors=True)
    n_out = len(report.excluded)
    if n_out:
        # Items left out (a write still queued, a damaged row): the next update reads them again, so it mustn't skip
        # the library as unchanged.
        (conf_dir() / "library.state").unlink(missing_ok=True)
        say(f"{n_out} item(s) left out of the compacted index; the next update reads them again: "
            + ", ".join(f"{k} ({why})" for k, why in list(report.excluded.items())[:10]))
    after = sum(p.stat().st_size for p in root.rglob("*") if p.is_file())
    saved = max(0, w["size"] - after)
    say(f"Compacted: {_gb(w['size'])} → {_gb(after)}")
    ev("compact", "done", f"Compacted: {_gb(w['size'])} → {_gb(after)}", saved=saved, left_out=n_out)
    if publish:   # (after an update, the update gives the index its version and copies it)
        from . import snapshot
        if snapshot.stamp() == 0:
            snapshot.publish()
    return 0
