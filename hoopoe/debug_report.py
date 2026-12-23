"""A debug report: one zip the researcher can send so Hoopoe can be looked into without his Mac (Help → Save Debug
Report…, or `hoopoe debug-report`). It holds versions, the status line's checks, the Corpus's counts and settings, the
last updates with their logs, and the end of the server's and the index's logs. Never his keys: anything that looks
like a token, a password or an email address is replaced by [removed], in every file."""
from __future__ import annotations

import io
import json
import platform
import re
import sqlite3
import time
import zipfile
from pathlib import Path

from . import __version__, paths

SECRET_KEY = re.compile(r"token|secret|password|passwd|api[_-]?key|cookie|auth|credential|email", re.I)
EMAIL = re.compile(r"[\w.+-]+@[\w-]+\.[\w.-]+")
LONG_SECRET = re.compile(r"\b(?:sk-[\w-]{12,}|[A-Fa-f0-9]{32,}|[A-Za-z0-9_\-]{40,})\b")
TAIL = 3000   # lines kept from the end of each log


def scrub(text: str, secrets: set[str] = frozenset()) -> str:
    for s in sorted((s for s in secrets if s and len(s) >= 6), key=len, reverse=True):
        text = text.replace(s, "[removed]")
    text = EMAIL.sub("[removed]", text)
    return LONG_SECRET.sub("[removed]", text)


def _scrub_obj(o, secrets: set[str]):
    if isinstance(o, dict):
        out = {}
        for k, v in o.items():
            if SECRET_KEY.search(str(k)) and v not in (None, "", [], {}):
                if isinstance(v, str):
                    secrets.add(v)
                out[k] = "[removed]"
            else:
                out[k] = _scrub_obj(v, secrets)
        return out
    if isinstance(o, list):
        return [_scrub_obj(v, secrets) for v in o]
    return o


def _tail(p: Path, n: int = TAIL) -> str:
    try:
        lines = p.read_text(encoding="utf-8", errors="replace").splitlines()
    except OSError:
        return ""
    return "\n".join(lines[-n:])


def _corpus_counts() -> dict:
    out = {}
    db = paths.read_root() / "current" / "chroma_db" / "chroma.sqlite3"
    if db.exists():
        try:
            con = sqlite3.connect(f"file:{db}?mode=ro", uri=True)
            out["passages"] = con.execute("SELECT count(*) FROM embeddings").fetchone()[0]
            out["metadata_keys"] = dict(con.execute("SELECT key, count(*) FROM embedding_metadata GROUP BY key"))
            con.close()
        except Exception as e:
            out["error"] = str(e)
    d = paths.index_conf_dir()
    for f in ("text-quality.json", "ocr/ocr-quality.json"):
        p = d / f
        if p.exists():
            try:
                q = json.loads(p.read_text(encoding="utf-8"))
                out[f] = {k: v for k, v in q.items() if not isinstance(v, (dict, list))} if isinstance(q, dict) else None
                out[f + " entries"] = len(q) if isinstance(q, (dict, list)) else None
            except Exception:
                pass
    for n in ("done", "failed", "hastext"):
        p = d / "ocr" / f"{n}.txt"
        if p.exists():
            out[f"ocr {n}"] = sum(1 for _ in p.open(encoding="utf-8", errors="replace"))
    return out


def _versions() -> dict:
    import importlib.metadata as md
    v = {"hoopoe": __version__, "python": platform.python_version(), "system": platform.platform()}
    for k in ("zotero-mcp-server", "chromadb", "fastapi"):
        try:
            v[k] = md.version(k)
        except md.PackageNotFoundError:
            pass
    try:
        from .indexer import SNAP_META as meta
    except Exception:
        meta = None
    if meta and meta.exists():
        try:
            m = json.loads(meta.read_text(encoding="utf-8"))
            v["index (as built)"] = {k: m.get(k) for k in ("id", "zotero_mcp", "chromadb", "embedding_model", "coverage")}
        except Exception:
            pass
    return v


def build(dest: Path, needs: list | None = None, history: list | None = None, log_text=None) -> Path:
    """The zip, in `dest`: Hoopoe debug report <date>.zip. `needs` (the status line), `history` (the last updates) and
    `log_text(run_id)` come from the running server; without them the report has the rest."""
    secrets: set[str] = set()
    files: dict[str, str] = {}
    settings = {}
    if paths.SETTINGS.exists():
        try:
            settings = _scrub_obj(json.loads(paths.SETTINGS.read_text(encoding="utf-8")), secrets)
        except Exception as e:
            settings = {"error": str(e)}
    files["settings.json"] = json.dumps(settings, indent=2, ensure_ascii=False)
    conf = paths.index_conf_dir() / "index.conf"
    if conf.exists():
        lines = []
        for ln in conf.read_text(encoding="utf-8", errors="replace").splitlines():
            k, _, v = ln.partition("=")
            if SECRET_KEY.search(k) and v.strip():
                secrets.add(v.strip().strip('"'))
                ln = f"{k}=[removed]"
            lines.append(ln)
        files["index.conf"] = "\n".join(lines)
    files["versions.json"] = json.dumps(_versions(), indent=2)
    files["corpus.json"] = json.dumps(_corpus_counts(), indent=2, ensure_ascii=False)
    if needs is not None:
        files["status-line.json"] = json.dumps(needs, indent=2, ensure_ascii=False)
    if history is not None:
        files["updates.json"] = json.dumps(history[:10], indent=2, ensure_ascii=False)
        if log_text:
            for h in history[:3]:
                try:
                    files[f"update-logs/{h['id']}.log"] = log_text(h["id"])
                except Exception:
                    pass
    for name, p in (("server.log", paths.HOME / "Library/Logs/Hoopoe-server.log"), ("index.log", paths.INDEX_LOG)):
        t = _tail(p)
        if t:
            files[f"logs/{name}"] = t
    for p in sorted(paths.LOGS.glob("*.log")) if paths.LOGS.is_dir() else []:
        if p != paths.INDEX_LOG:
            files.setdefault(f"logs/{p.name}", _tail(p))
    files["README.txt"] = (f"Hoopoe debug report, {time.strftime('%Y-%m-%d %H:%M')}, Hoopoe {__version__}.\n"
                           "Tokens, passwords and email addresses were replaced by [removed]. Titles and authors from "
                           "your library appear in the logs.\n")
    dest.mkdir(parents=True, exist_ok=True)
    out = dest / f"Hoopoe debug report {time.strftime('%Y-%m-%d %H.%M')}.zip"
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w", zipfile.ZIP_DEFLATED) as z:
        for name, text in files.items():
            z.writestr(f"hoopoe-debug/{name}", scrub(text, secrets))
    out.write_bytes(buf.getvalue())
    return out
