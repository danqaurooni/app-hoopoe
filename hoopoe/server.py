"""Local HTTP API for the Mac app, and the pages it embeds (127.0.0.1 only, with a per-launch key)."""
from __future__ import annotations

import asyncio
import contextvars
import json
import os
import urllib.parse
import signal
import platform
import re
import secrets
import shutil
import subprocess
import threading
import sys
import time
import traceback
import uuid
from collections import deque
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from fastapi import FastAPI, HTTPException, Query, Request
from fastapi.responses import HTMLResponse, JSONResponse, PlainTextResponse, StreamingResponse
from fastapi.staticfiles import StaticFiles
from pydantic import BaseModel

from . import __version__, claude_auth, folder_source
from .config import Settings
from .engine import (_fake, COMMENT_GUIDE, COMMENTS_SKILL, DEPTHS, EFFORTS, LANGUAGES, LENGTHS, MODELS, comment_stream, draft_profile,
                     fallback_title, make_summary, make_title, run_turn, BUILTIN_SKILLS, note_relate, skill_slug)
from .library import Library, LibraryError
from .maintenance import Maintenance, pick
from .memory import PROVENANCES, brief, infer_controls
from . import scope as scopes
from . import undo, vault
from .records import DEVICE, Store
from . import models as model_lists
from . import loads, paths, repeat, updates, zotero_tags
from .rerank import DEFAULT_MODEL as RERANK_DEFAULT, Reranker
from .words import count

STATIC = Path(__file__).parent / "static"

INDEX_KEYS = {
    # key: (label, as the Corpus and Settings → Corpus name it; kind, options, needs_rebuild)
    "PDF_DIR": ("PDF and EPUB folder", "path", None, False),
    "EMBED_MODEL": ("Embedding model", "model", None, True),
    "WHOLE_TEXT": ("Read whole books", "choice", ["yes", "no"], False),
    "COMPACT": ("Compact after each update", "choice", ["yes", "no"], False),
    "COMPACT_SHARE": ("Compact when deleted passages are at least (% of the Corpus)", "text", None, False),
    "COMPACT_GB": ("Compact when deleted passages take at least (GB)", "text", None, False),
    "RERANK": ("Rerank results", "choice", ["yes", "no"], False),
    "ZOTERO_TAGS": ("Tag items with no attachment", "choice", ["yes", "no"], False),
    "NOTEXT_TAG": ("The tag for items with no attachment", "text", None, False),
    "MISREAD_TAGGING": ("Tag items with poor text", "choice", ["yes", "no"], False),
    "MISREAD_TAG": ("The tag for items with poor text", "text", None, False),
    "FIX_EPUBS": ("Fix EPUBs that open blank", "choice", ["yes", "no"], False),
    "READ_TAGGING": ("Tag items your notebooks cite", "choice", ["yes", "no"], False),
    "READ_TAG": ("The tag for items your notebooks cite", "text", None, False),
    "RERANK_MODEL": ("Reranker", "model", None, False),
    "NOTES_ENABLED": ("Notebooks", "choice", ["yes", "no"], False),
    "VAULT_DIR": ("Notebooks' folder", "path", None, False),
    "NOTES_EXCLUDE": ("Skip folders", "text", None, False),
    "WEB_DOMAINS": ("Sites", "text", None, False),
    "OCR_ENABLED": ("OCR scanned PDFs", "choice", ["yes", "no"], False),
    "OCR_ENGINE": ("OCR engine", "choice", ["apple", "tesseract"], False),
    "OCR_LANGS": ("OCR languages", "text", None, False),
    "MISREAD_BELOW": ("Read again below (% text quality)", "text", None, False),
    "BACKUP_ENABLED": ("Keep originals", "choice", ["yes", "no"], False),
    "BACKUP_DIR": ("Originals' folder", "path", None, False),
}


def said(key: str, value: str) -> str:
    """A setting's change as the Activity list says it: "Read whole books: on", not "WHOLE_TEXT set to yes"."""
    label = INDEX_KEYS.get(key, (key,))[0]
    return f"{label}: " + {"yes": "on", "no": "off"}.get(value, value or "(empty)")

# Settings in the Corpus pane that are Hoopoe's own (kept in its settings, not the index tool's index.conf).
OWN_INDEX_KEYS = {"RERANK": "rerank", "RERANK_MODEL": "rerank_model", "ZOTERO_TAGS": "zotero_tags", "FIX_EPUBS": "fix_epubs",
                   "NOTEXT_TAG": "notext_tag", "MISREAD_TAGGING": "misread_tagging", "MISREAD_TAG": "misread_tag", "READ_TAGGING": "read_tagging", "READ_TAG": "read_tag"}
# What the index tool assumes when index.conf doesn't say (settings added after the index was set up).
INDEX_DEFAULTS = {"WHOLE_TEXT": "yes", "COMPACT": "yes", "COMPACT_SHARE": "15", "COMPACT_GB": "1", "RERANK": "no", "ZOTERO_TAGS": "no", "MISREAD_TAGGING": "no", "RERANK_MODEL": RERANK_DEFAULT, "FIX_EPUBS": "yes", "EMBED_MODEL": "bge-m3", "NOTES_ENABLED": "no", "OCR_ENABLED": "yes", "OCR_ENGINE": "apple", "MISREAD_BELOW": "92", "BACKUP_ENABLED": "yes"}


class ContextIn(BaseModel):
    title: str
    sources: dict


class NewConv(BaseModel):
    title: str = ""
    description: str = ""
    context: list = []
    controls: dict = {}


class Sources(BaseModel):
    tags: list[str] | None = None
    add: list[str] = []
    remove: list[str] = []
    restore: bool = False   # drop every item added or removed by hand: back to what the tags bring in


class VoiceIn(BaseModel):
    name: str | None = None
    slug: str | None = None
    authors: list[str] | None = None
    include: list[str] | None = None
    exclude: list[str] | None = None
    profile: str | None = None
    notes: str | None = None


class ConvUpdate(BaseModel):
    title: str | None = None
    pinned: bool | None = None
    controls: dict | None = None
    context: list | None = None
    archived: bool | None = None
    deleted: bool | None = None


class Rename(BaseModel):
    title: str


class AskConv(BaseModel):
    question: str
    conversation_id: str | None = None
    context: list = []
    depth: str = "standard"
    language: str = "standard"
    length: str = "paragraph"
    voice: str = ""
    model: str = ""
    effort: str = ""
    retry: bool = False   # the same question again after it failed (signing in again): not added a second time
    conversations: list = []   # other conversations named with @: read for this question and the later ones (0.44.67)
    mentions: list = []   # Zotero item keys named with @ in the question: in scope for this question and the conversation's later ones (0.44.43)


class PromptIn(BaseModel):
    name: str
    body: str


class FileIn(BaseModel):
    name: str
    text: str = ""
    base64: str = ""


# The conversation's fonts, five each (Settings → Appearance). Questions: a person writing (The Artisan, installed in
# Font Book, and Noteworthy) or plain sans; answers: machine type; comments: Helvetica Neue by default.
QUESTION_FONTS = ("newyork", "iowan", "charter", "georgia", "sfpro", "artisan", "noteworthy", "helvetica", "sfmono")
ANSWER_FONTS = ("newyork", "iowan", "charter", "georgia", "sfpro", "sfmono", "menlo", "monaco", "andale")
ELI_FONTS = ("helvetica", "avenir", "rounded", "noteworthy", "chalkboard")


def _font_choice(value, allowed, default):
    """A stored choice, or the default."""
    return value if value in allowed else default


class Appearance(BaseModel):
    accent: str | None = None
    font: str | None = None
    theme: str | None = None
    font_size: str | None = None
    icon_color: str | None = None
    icon_style: str | None = None
    palette: str | None = None         # the theme: grey, patina, sand
    response_font: str | None = None
    question_font: str | None = None
    eli_font: str | None = None        # comments in the margin (the ELI pane's font before 0.21)
    cite_color: str | None = None
    usage_from: int | None = None      # Claude usage shows around Send from this share used (101: never)
    cite_style: str | None = None      # sidenotes (a number, the source in the margin) or text (Author Year, p. N)
    margins: str | None = None         # around the conversation's text: wide, medium, narrow (Settings → Appearance)
    line_spacing: str | None = None    # between the conversation's lines: compact, medium, airy
    voice_searches: int | None = None
    notice_position: str | None = None   # where the app shows notifications: top-right, top-left, bottom-right, bottom-left
    show_options: bool | None = None   # the options under the question box: always shown, or only when asked for


class DraftRequest(BaseModel):
    previous: str = ""   # a draft that stopped when its searches ran out: go on from it


class IndexSetting(BaseModel):
    key: str
    value: str


class MemoryUpdate(BaseModel):
    text: str | None = None
    state: str | None = None
    pinned: bool | None = None
    provenance: str | None = None
    flagged: bool | None = None


class PathIn(BaseModel):
    path: str
    force: bool = False


class PickIn(BaseModel):
    kind: str


class Activity(BaseModel):
    text: str
    level: str = "info"
    kind: str = "notice"


class FeedbackPick(BaseModel):
    ids: list[str]
    logs: bool = True


class Feedback(BaseModel):
    text: str
    client_log: list = []
    view: dict = {}


def clean_controls(c: dict | None) -> dict:
    """A conversation's saved answer settings: only known keys with known values."""
    c = c or {}
    out = {k: c[k] for k, allowed in (("depth", DEPTHS), ("language", LANGUAGES), ("length", LENGTHS),
                                      ("model", MODELS), ("effort", EFFORTS)) if c.get(k) in allowed}
    if isinstance(c.get("voice"), str):
        out["voice"] = c["voice"]
    if c.get("named"):   # named by the researcher (New conversation): Hoopoe doesn't retitle it
        out["named"] = True
    return out


def slugify(name: str) -> str:
    s = re.sub(r"[^\w]+", "-", name.strip().lower(), flags=re.U).strip("-")
    return s or "voice"


# Preferences that follow you from Mac to Mac (through the synced records); the rest (folders, paths, the Zotero
# token, the index's own settings) belong to each Mac. The app's own (hotkeys, pinned projects and their order) are
# kept here too, as JSON, through /api/prefs.
# Kept for the app and Settings' pages through /api/prefs: hotkeys, pinned contexts, the order of the Corpus's tabs.
APP_PREFS = ("hotkeys", "pinned_projects", "pin_order", "index_tabs", "index_cards", "option_order", "space_order")
SYNCED_PREFS = {
    "accent", "theme", "font", "font_size", "response_font", "question_font", "eli_font", "cite_color", "cite_style", "usage_from",
    "principles",
    "margins", "line_spacing", "icon_style", "palette", "icon_color", "show_options", "notice_position", "voice_searches",
    "update_mode", "update_check", "rerank", "rerank_model", "zotero_tags",
    "hotkeys", "pinned_projects", "pin_order", "index_tabs", "index_cards",
}


def sync_prefs(settings: Settings, store: Store) -> None:
    """Hooks synced preferences into Settings: a change saved here also goes into the records; a newer one from the
    other Mac is taken into settings.json (pull_synced, at each status check). The first time, this Mac's current
    values go in (those set here, not defaults), dated by settings.json's last change: where both Macs set one, the
    Mac whose settings changed last wins."""
    plain_save = settings.save

    def save(**changes):
        plain_save(**changes)
        shared = {k: v for k, v in changes.items() if k in SYNCED_PREFS}
        if shared:
            store.append("settings.changed", shared)
            settings._prefs_seen = max(getattr(settings, "_prefs_seen", 0), time.time())

    def pull() -> float:
        prefs = store.prefs()
        newer = {k: v for k, (v, ts) in prefs.items() if k in SYNCED_PREFS and settings.raw.get(k) != v}
        if newer:
            plain_save(**newer)
        return max((ts for _, ts in prefs.values()), default=0.0)

    settings.save, settings.pull_synced = save, pull
    have = store.prefs()
    try:
        when = settings.path.stat().st_mtime
    except OSError:
        when = time.time()
    try:   # only what was set on this Mac, not defaults it never changed
        own = json.loads(settings.path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        own = {}
    seed = {k: own[k] for k in SYNCED_PREFS if k in own and k not in have}
    if seed:
        store.append("settings.changed", seed, ts=when)
    pull()


ICON_STYLES = ("ink", "tips", "wash", "seal", "dark")   # the app icons (0.44.49): treatments of the one-line bird


# What the window waits for while someone types or looks (the @ list, the scope) has threads of its own (0.44.71): the
# shared ones are few (processors + 4), and a handful of slow jobs there held every lookup up behind them.
QUICK = ThreadPoolExecutor(8, thread_name_prefix="quick")


async def quick(f, *args):
    return await asyncio.get_running_loop().run_in_executor(QUICK, contextvars.copy_context().run, f, *args)


def create_app(settings: Settings | None = None, token: str | None = None) -> FastAPI:
    settings = Settings() if settings is None else settings
    store = Store(settings["data_dir"], settings["sync_dir"])
    journal = undo.Journal(store, principles=lambda v: settings.save(principles=v))
    sync_prefs(settings, store)
    seeded = list(settings.get("skills_seeded") or [])
    for sk in BUILTIN_SKILLS:   # the built-in skills, once: edited or deleted, they stay so
        if sk["id"] not in seeded:
            if not store.prompt(sk["id"]):
                store.save_prompt(None, new_id=sk["id"], **{k: v for k, v in sk.items() if k != "id"})
            seeded.append(sk["id"])
    # How Hoopoe answers a comment in an answer's margin: a skill, its length ("about N words") and its guidance.
    if "skill-comments" not in seeded:
        if not store.prompt("skill-comments"):
            store.save_prompt(None, new_id="skill-comments", name="comments", kind="comments", builtin=True,
                              body=COMMENTS_SKILL.format(words=200, guide=COMMENT_GUIDE.strip()))
        seeded.append("skill-comments")
    if seeded != list(settings.get("skills_seeded") or []):
        settings.save(skills_seeded=seeded)
    library = Library(settings.tool_path("zotero_cli"), settings["zotero_mcp_config"])
    library.catalog.refresh()   # read before the first @
    loads.warm()
    library.reranker = Reranker(lambda: settings.get("rerank_model") or RERANK_DEFAULT)
    library.rerank_on = lambda: bool(settings.get("rerank"))
    token = token or secrets.token_urlsafe(24)
    events: deque = deque(maxlen=1500)  # the server's side of a feedback report

    log_dir = Path(settings["data_dir"]) / "logs"
    log_dir.mkdir(parents=True, exist_ok=True)
    for old in log_dir.glob("activity-*.jsonl"):  # keep two weeks
        if old.stat().st_mtime < time.time() - 14 * 86400:
            old.unlink(missing_ok=True)

    def log(event: str, msg: str = "", level: str = "info", **info):
        """One line of the running log: kept in memory for feedback reports and appended to the day's file.
        `msg` is the human-readable sentence shown in Help → Activity Log."""
        e = {"t": round(time.time(), 3), **info, "kind": event, "level": level}
        if msg:
            e["msg"] = msg
        events.append(e)
        try:
            with open(log_dir / f"activity-{time.strftime('%Y-%m-%d')}.jsonl", "a", encoding="utf-8") as f:
                f.write(json.dumps(e, ensure_ascii=False, default=str) + "\n")
        except OSError:
            pass

    maint = Maintenance(settings, store, library, log)
    app = FastAPI(title="Hoopoe", docs_url=None, redoc_url=None)
    app.state.token, app.state.store, app.state.library, app.state.settings = token, store, library, settings
    log("server.start", f"Hoopoe {__version__} started on {DEVICE}", version=__version__, device=DEVICE)

    @app.middleware("http")
    async def check_token(request: Request, call_next):
        if request.url.path.startswith("/api/") and request.headers.get("x-hoopoe-token") != token:
            return JSONResponse({"detail": "Missing or wrong key. Quit Hoopoe and open it again."}, status_code=401)
        t0 = time.time()
        try:
            act = undo.Act() if undo.undoable(request.method, request.url.path) else None
            with journal.within(act):
                resp = await call_next(request)
            if act:
                act.open = False
                if resp.status_code < 400:
                    journal.push(act)
        except Exception as e:
            log("server.exception", f"Internal error on {request.url.path}: {type(e).__name__}", "error", path=request.url.path, error=f"{type(e).__name__}: {e}",
                trace=traceback.format_exc()[-2000:])
            raise
        if request.url.path.startswith("/api/") and request.url.path not in ("/api/maintenance", "/api/status"):
            log("http", method=request.method, path=request.url.path, status=resp.status_code,
                ms=round((time.time() - t0) * 1000))
        return resp

    app.mount("/static", StaticFiles(directory=STATIC), name="static")

    @app.get("/")
    async def page(embed: str = ""):
        """The pages the Mac app shows inside its windows (Settings, Feedback, a voice, a scope)."""
        if not embed:
            return HTMLResponse("<!doctype html><meta charset=utf-8><title>Hoopoe</title><body style='font:15px -apple-system,sans-serif;"
                                "margin:15vh auto;max-width:28em;line-height:1.5'><h1>Hoopoe</h1><p>Hoopoe runs in its Mac app. "
                                "Open <b>Hoopoe</b> from Applications (this address is only its engine room).</p>")
        html = (STATIC / "index.html").read_text(encoding="utf-8").replace("{{V}}", __version__)
        return HTMLResponse(html, headers={"Cache-Control": "no-cache"})

    # ---------- status ----------

    @app.get("/api/status")
    async def status():
        new = store.ingest()
        if new:
            log("sync.ingest", f"{count(new, 'change')} arrived from your other Mac", records=new)
        prefs_ts = settings.pull_synced()
        job = maint.job
        return {"records_ingested": new, "pending_downloads": store.pending_downloads,
                "index_busy": library.index_busy(), "update_running": library.update_running(),
                "read_copy": bool(library.read_copy()), "sync_dir": settings["sync_dir"], "version": __version__,
                "prefs_ts": prefs_ts,
                "notes": library.notes_info(),
                "maintenance": (maint.summary() or {}).get("doing") if job and not job.get("finished") else None,
                "job": maint.summary(),
                "index_updated": next((h.get("finished") for h in maint.history(50)
                                       if h.get("kind") == "update" and h.get("result") in ("ok", "warnings") and h.get("finished")), None),
                "rerank": {"on": bool(settings.get("rerank")), "state": library.reranker.state, "error": library.reranker.error,
                           "model": settings.get("rerank_model") or RERANK_DEFAULT, "ready": library.reranker.ready()},
                "engine": "test" if _fake() else (settings.claude_cli or "claude not found")}

    # ---------- Zotero tags and contexts (stored as "workspaces", their name before 0.9) ----------

    @app.get("/api/tags")
    async def tags(pattern: str = "*"):
        try:
            return {"tags": await asyncio.to_thread(library.list_tags, pattern)}
        except LibraryError as e:
            raise HTTPException(502, str(e))


    rerank_errors: set[str] = set()

    def rerank_failed(msg: str):
        if msg not in rerank_errors:   # once per error, not once per search
            rerank_errors.add(msg)
            log("rerank.failed", f"Reranking is on, but {msg}. Searches keep the Corpus's own order meanwhile.", level="warn")

    library.on_rerank_error = rerank_failed
    library.on_search_error = lambda tool, msg, trace: log(
        "search.failed", f"{tool} failed: {msg}", "error", tool=tool, error=msg, trace=trace)
    @app.get("/api/contexts")
    async def workspaces():
        store.ingest()
        return [{k: v for k, v in w.items() if k != "manifest"} | {"tags": w["manifest"].get("tags", []), "notebooks": bool(((w["rule"].get("sources") or {}).get("vault") or {}).get("on")),
                "n_added": len(w["rule"].get("include", [])), "n_removed": len(w["rule"].get("exclude", []))}
                for w in store.workspaces()]

    def refresh_one(ws: dict, rule: dict | None = None) -> dict:
        """A context's items, worked out again from its rule (its tags may bring in new items, or lose some).

        A context of sources (0.24: library, vault, web, folder, each whole or curated with + and −) is worked out
        from its sources (resolve_sources). Until 0.40.2 every context went through the older rule (tags and items
        only), which a context of sources hasn't got: each update's "Refresh scopes" emptied them, and answers then
        found "zero items" in scope. A result that loses every item while all its tags matched nothing (Zotero's
        command line out of reach, say) isn't saved either: the context keeps what it had."""
        rule = rule or ws["rule"]
        src = rule.get("sources")
        m = resolve_sources(src) if src else library.resolve(rule)
        old, new = set(ws["manifest"].get("items", {})), set(m.get("items", {}))
        if old and not new and not m.get("whole") and not m.get("off") \
                and m.get("tags") and set(m.get("unmatched_tags") or []) >= set(m["tags"]):
            raise LibraryError(f"none of its tags ({', '.join(m['tags'])}) matched anything; kept as it was")
        store.update_workspace(ws["id"], manifest=m, **({"rule": rule} if rule is not ws["rule"] else {}))
        gone, flagged = set() if m.get("whole") else old - new, 0
        for mem in store.memories(ws["id"]):
            keys = [e["key"] for e in mem["evidence"]]
            lost = [k for k in keys if k in gone]
            if lost and not mem["flagged"]:
                store.update_memory(mem["id"], flagged=True,
                                    flag_reason=f"source {', '.join(lost)} is no longer in this scope")
                flagged += 1
            elif mem["flagged"] and (mem.get("flag_reason") or "").endswith(("is no longer in this scope", "is no longer in this context")) \
                    and (m.get("whole") or all(k in new for k in keys)):
                store.update_memory(mem["id"], flagged=False, flag_reason="")   # its sources are back
        return {"n_items": len(new), "added": len(new - old), "removed": len(gone), "flagged": flagged, "whole": bool(m.get("whole"))}

    def has_tags(ws: dict) -> bool:
        """A scope whose items come (partly) from Zotero tags: tagging an item in Zotero changes it."""
        src = (ws.get("rule") or {}).get("sources")
        if src:
            lib = src.get("library") or {}
            return bool(lib.get("on")) and any(k == "tag" for s, k, *_ in lib.get("rules", []))
        return bool((ws.get("rule") or {}).get("tags"))

    zotero_seen = {"version": None}

    def zotero_changed() -> None:
        """Zotero wrote to its database (zotero_watch, 0.42.3). If the library's version moved, each context made from
        tags is worked out again and saved only if its items differ: an item tagged in Zotero is in scope at once."""
        from . import zotero_watch
        v = zotero_watch.library_version()
        if v is not None and v == zotero_seen["version"]:
            return
        zotero_seen["version"] = v
        library.catalog.refresh()
        for ws in store.workspaces():
            if not has_tags(ws):
                continue
            try:
                src = ws["rule"].get("sources")
                m = resolve_sources(src) if src else library.resolve(ws["rule"])
                if set(m.get("items", {})) == set(ws["manifest"].get("items", {})):
                    continue
                r = refresh_one(ws)
                log("context.zotero", f"“{ws['title']}” follows your library's tags: {r['added']} item(s) joined, {r['removed']} left",
                    workspace=ws["id"], **r)
            except Exception as e:
                log("context.zotero", f"Couldn't check “{ws['title']}” against your library's tags: {e}", "warn", workspace=ws["id"])

    def repair_contexts():
        """After launch: contexts of sources that an update emptied (before 0.40.2) worked out again from their
        sources, and the memories flagged then unflagged when their sources are back."""
        spaces = store.workspaces()
        # Scopes that lost their sources to "Add to scope" (before 0.44.65: see edit_sources), from the records: the
        # sources they had, with what was added and removed since.
        for wid, src in store.lost_sources([w["id"] for w in spaces if not w["rule"].get("sources")]).items():
            ws = store.workspace(wid)
            try:
                r0 = ws["rule"]
                src = edit_sources(src, r0.get("include", []), r0.get("exclude", []), r0.get("tags") or None)
                r = refresh_one(ws, {"tags": [], "include": [], "exclude": [], "sources": src})
                log("context.repair", f"“{ws['title']}” had shrunk to the sources added to it; its scope is back: "
                    + ("the whole library" if r["whole"] else f"{r['n_items']} item(s)"), "warn", workspace=wid, **r)
            except Exception as e:
                log("context.repair", f"Couldn't restore the scope “{ws['title']}”: {e}", "warn", workspace=wid)
        for ws in store.workspaces():
            src = (ws.get("rule") or {}).get("sources")
            lib = (src or {}).get("library") or {}
            if not src or not lib.get("on") or ws["manifest"].get("whole") or ws["manifest"].get("items"):
                continue   # (a whole-library context had lost its "whole" too: it's worked out again here as well)
            try:
                r = refresh_one(ws)
                log("context.repair", f"“{ws['title']}” had lost its items to a refresh; worked out again: {r['n_items']} item(s)", "warn",
                    workspace=ws["id"], **r)
            except Exception as e:
                log("context.repair", f"Couldn't work out “{ws['title']}” again: {e}", "warn", workspace=ws["id"])

    def refresh_all() -> dict:
        tot = {"workspaces": 0, "added": 0, "removed": 0, "flagged": 0}
        for ws in store.workspaces():
            try:
                r = refresh_one(ws)
            except LibraryError as e:
                log("refresh.error", f"Couldn't refresh “{ws['title']}”: {e}", "error", workspace=ws["id"], error=str(e))
                continue
            tot["workspaces"] += 1
            for k in ("added", "removed", "flagged"):
                tot[k] += r[k]
        return tot

    def edit_rule(old: dict, body: Sources) -> dict:
        rule = {"tags": body.tags if body.tags is not None else old.get("tags", []),
                "include": [] if body.restore else list(old.get("include", [])),
                "exclude": [] if body.restore else list(old.get("exclude", []))}
        for k in body.add:
            if k in rule["exclude"]:
                rule["exclude"].remove(k)
            if k not in rule["include"]:
                rule["include"].append(k)
        for k in body.remove:
            if k in rule["include"]:
                rule["include"].remove(k)
            if k not in rule["exclude"]:
                rule["exclude"].append(k)  # harmless if no tag brings it in; keeps it out if one does
        return rule

    def edit_sources(src: dict, add=(), remove=(), tags=None, restore: bool = False) -> dict:
        """A scope's sources with items (or tags) added to its library part, or removed. The whole library stays
        whole: what is added is in it already. Until 0.44.65 this went through the older rule, which can't say "all
        of it": one item added left the scope with that item alone, its notebooks, sites and folder gone."""
        src = clean_sources(src)
        lib = src["library"]
        if lib.get("start"):
            works = scopes.Works(library.catalog, notebooks())
            for sign, keys in (("+", add), ("-", remove)):
                for k in keys:
                    src, _ = scopes.change(src, sign, "item", k, "", works)
            return src
        plus = lambda: any(r[0] == "+" for r in lib["rules"])   # noqa: E731
        whole = lib["on"] and not plus()
        drop = lambda sign, kind, vals=None: lib.update(rules=[   # noqa: E731
            r for r in lib["rules"] if not (r[0] == sign and r[1] == kind and (vals is None or r[2] in vals))])
        if restore:
            drop("+", "item"); drop("-", "item")
        drop("-", "item", set(add)); drop("+", "item", set(remove))
        if not whole:
            if tags is not None:
                drop("+", "tag"); lib["rules"] += [["+", "tag", t, "#" + t] for t in tags if t.strip()]
            have = {r[2] for r in lib["rules"] if r[:2] == ["+", "item"]}
            lib["rules"] += [["+", "item", k, ""] for k in dict.fromkeys(add) if k not in have]
        out = {r[2] for r in lib["rules"] if r[:2] == ["-", "item"]}
        lib["rules"] += [["-", "item", k, ""] for k in dict.fromkeys(remove) if k not in out]
        if not whole:
            lib["on"] = plus()   # its last item gone, it is empty, not everything
        return src

    @app.put("/api/contexts/{wid}/sources")
    async def ws_sources(wid: str, body: Sources):
        """Change a workspace's tags, add items one by one, or remove items (even ones its tags bring in)."""
        ws = store.workspace(wid) or _404()
        old = ws["rule"]
        if old.get("sources"):
            rule = {**old, "sources": edit_sources(old["sources"], body.add, body.remove, body.tags, body.restore)}
        else:   # from before 0.24, or made from picked items: tags and items only
            rule = edit_rule(old, body)
        try:
            r = await asyncio.to_thread(refresh_one, ws, rule)
        except LibraryError as e:
            raise HTTPException(502, str(e))
        log("workspace.sources", workspace=wid, add=len(body.add), remove=len(body.remove), restore=body.restore, **r)
        return r

    # ---------- contexts of sources (0.24): library, vault, web, folder; each whole, or curated with + and − ----------

    SOURCE_KINDS = {"library": {"tag", "item"}, "vault": {"vault", "folder", "tag"}, "web": {"site"}, "folder": {"subfolder", "kind"}}

    def clean_sources(src: dict) -> dict:
        out = {}
        for name, kinds in SOURCE_KINDS.items():
            s = (src or {}).get(name) or {}
            rules = []
            for r in s.get("rules", []):
                if isinstance(r, (list, tuple)) and len(r) >= 3 and r[0] in ("+", "-", "−") and r[1] in kinds and str(r[2]).strip():
                    rules.append(["+" if r[0] == "+" else "-", r[1], str(r[2]).strip()[:300], str(r[3])[:300] if len(r) > 3 else ""])
            out[name] = {"on": bool(s.get("on")), "rules": rules}
            if name == "library" and s.get("start") in ("all", "none"):
                out[name]["start"] = s["start"]     # its rules are read in order (scope.py)
            if name == "folder":
                out[name]["path"] = str(s.get("path") or "")[:1000]
        return out

    def resolve_sources(src: dict) -> dict:
        """The scope's library part as a manifest: its items (curated), or "whole" with the items left out."""
        lib = src.get("library") or {}
        if not lib.get("on"):
            return {"tags": [], "items": {}, "off": True}
        if lib.get("start"):
            return scopes.manifest(lib, scopes.Works(library.catalog, notebooks()))
        rules = lib.get("rules", [])
        tags = [v.lstrip("#") for s, k, v, *_ in rules if s == "+" and k == "tag"]
        inc = [v for s, k, v, *_ in rules if s == "+" and k == "item"]
        out_items = [v for s, k, v, *_ in rules if s == "-" and k == "item"]
        out_tags = [v.lstrip("#") for s, k, v, *_ in rules if s == "-" and k == "tag"]
        left_out = set(out_items)
        if out_tags:
            left_out |= set(library.resolve_tags(out_tags)["items"])
        if not tags and not inc:
            return {"tags": [], "items": {}, "whole": True, "out": sorted(left_out)}
        m = library.resolve({"tags": tags, "include": inc, "exclude": sorted(left_out)})
        m["out"] = sorted(left_out)
        return m

    def ctx_view(w: dict) -> dict:
        src = w["rule"].get("sources")
        if not src:   # a context from before 0.24: the library, curated by its tags and items
            r = w["rule"]
            items = w["manifest"].get("items", {})
            rules = [["+", "tag", t, "#" + t] for t in r.get("tags", [])] + \
                    [["+", "item", k, _item_label(items.get(k) or {}) or k] for k in r.get("include", [])] + \
                    [["-", "item", k, k] for k in r.get("exclude", [])]
            src = clean_sources({"library": {"on": True, "rules": rules}})
        # Every item named as people name it, "Pinch & Bijker 1984", its title alongside (0.44.0: an item added
        # before labels were kept showed as its key, "NTHNHKSD"). From the context's own list, else from Zotero.
        lib = src.get("library") or {}
        keys = [r[2] for r in lib.get("rules", []) if r[1] == "item"]
        if keys:
            known = w["manifest"].get("items", {}) or {}
            meta = {k: known[k] for k in keys if known.get(k, {}).get("title")}
            missing = [k for k in keys if k not in meta]
            if missing:
                try:
                    meta.update(library.items_meta(missing))
                except Exception:
                    pass
            lib = {**lib, "rules": [r if r[1] != "item" else
                                    [r[0], r[1], r[2], _short(meta.get(r[2]) or {}) or r[3] or r[2], (meta.get(r[2]) or {}).get("title", "")]
                                    for r in lib.get("rules", [])]}
            src = {**src, "library": lib}
        m = w["manifest"]
        return {"id": w["id"], "title": w["title"], "sources": src,
                "counts": {"items": None if m.get("whole") else len(m.get("items", {})), "whole": bool(m.get("whole")),
                           "left_out": len(m.get("out", []))}}

    def _short(v: dict) -> str:
        """"Pinch & Bijker 1984": the authors as item_summary gives them, and the year."""
        return " ".join(x for x in [(v.get("authors") or "").strip(), str(v.get("year") or "")] if x)

    def _item_label(v: dict) -> str:
        return " ".join(x for x in [(v.get("authors") or "").split(",")[0].strip(), f"({v['year']})" if v.get("year") else "",
                                    (v.get("title") or "")[:60]] if x)

    @app.get("/api/contexts/{wid}")
    async def context_get(wid: str):
        return ctx_view(store.workspace(wid) or _404())

    @app.post("/api/contexts")
    async def context_new(body: ContextIn):
        title = body.title.strip()[:80]
        if not title:
            raise HTTPException(400, "A scope needs a name.")
        src = clean_sources(body.sources)
        try:
            m = await asyncio.to_thread(resolve_sources, src)
        except LibraryError as e:
            raise HTTPException(502, str(e))
        ws = store.create_workspace(title, {"tags": [], "include": [], "exclude": [], "sources": src}, m)
        log("context.created", f"Scope “{title}” made", workspace=ws["id"])
        return ctx_view(store.workspace(ws["id"]))

    @app.put("/api/contexts/{wid}")
    async def context_save(wid: str, body: ContextIn):
        w = store.workspace(wid) or _404()
        title = body.title.strip()[:80] or w["title"]
        src = clean_sources(body.sources)
        try:
            m = await asyncio.to_thread(resolve_sources, src)
        except LibraryError as e:
            raise HTTPException(502, str(e))
        store.update_workspace(wid, title=title, rule={**w["rule"], "sources": src}, manifest=m)
        return ctx_view(store.workspace(wid))

    @app.post("/api/contexts/size")
    async def context_size(body: dict):
        """How much of the library a context's sources take in (the New Scope sheet's line): {whole, out} for all
        of it but what is left out, else {items}."""
        try:
            m = await asyncio.to_thread(resolve_sources, clean_sources(body.get("sources") or {}))
        except Exception as e:
            raise HTTPException(400, str(e)[:200])
        if m.get("off"):
            return {"off": True}
        if m.get("whole"):
            return {"whole": True, "out": len(m.get("out") or [])}
        return {"items": len(m.get("items") or {})}

    @app.get("/api/contexts-suggest")
    async def context_suggest(source: str, q: str = "", path: str = ""):
        """What a source has, for the + and − list: [{kind, value, label, count}]."""
        q = q.strip().lstrip("#")
        def run() -> list:
            out = []
            if source == "library":
                try:
                    for t in library.list_tags(f"*{q}*" if q else "*")[:12]:
                        out.append({"kind": "tag", "value": t["tag"], "label": "#" + t["tag"], "count": t.get("count") or ""})
                except LibraryError:
                    pass
                if len(q) >= 2:
                    try:
                        for it in library.search_items(q, 8):
                            out.append({"kind": "item", "value": it["key"], "label": _short(it) or _item_label(it), "title": it.get("title", ""), "count": ""})
                    except LibraryError:
                        pass
            elif source == "vault":
                try:
                    names = vault.vaults() if vault.cli() else []
                except vault.VaultError:
                    names = []
                for n in names:
                    if q.lower() in n.lower():
                        out.append({"kind": "vault", "value": n, "label": n, "count": ""})
                for n in names:
                    root = vault.path(n)
                    for sub in folder_source.subfolders(root, q, depth=2)[:30] if root else []:
                        out.append({"kind": "folder", "value": f"{n}/{sub}", "label": f"{n}/{sub}", "count": ""})
            elif source == "web":
                # the sites indexed, then scholarly sites by address or name, then the web's own (sites.py)
                from . import sites as site_list
                conf = paths.index_conf_dir() / "index.conf"
                listed = _read_shell_conf(conf, ["WEB_DOMAINS"]).get("WEB_DOMAINS", "") if conf.exists() else ""
                known = [x.strip() for x in listed.split(";") if x.strip()]
                c = site_list.clean(q)
                out += [{"kind": "site", "value": s, "label": s, "count": "indexed"} for s in known if c and c in s.lower()]
                out += site_list.suggest(q, {o["value"] for o in out})
            elif source == "folder":
                out += [{"kind": "subfolder", "value": d, "label": d, "count": ""} for d in folder_source.subfolders(path, q)[:30]]
                out += [{"kind": "kind", "value": k, "label": k, "count": ""} for k in folder_source.KINDS if q.lower() in k]
            return out[:40]
        return await asyncio.to_thread(run)

    @app.post("/api/conversations")
    async def conversation_new(body: NewConv):
        """A conversation made before its first question (the New conversation sheet)."""
        title = body.title.strip()[:120] or "New conversation"
        ctx = clean_context(body.context) or [{"type": "library"}]
        if body.description.strip():
            ctx = [a for a in ctx if a["type"] != "brief"] + [{"type": "brief", "id": "brief", "text": body.description.strip()[:4000]}]
        c = store.create_conversation("", title)
        store.update_conversation(c["id"], context=ctx, controls=clean_controls({**body.controls, "named": bool(body.title.strip())}))
        return store.conversation(c["id"])

    @app.get("/api/collections/items")
    async def collection_items(tag: str):
        try:
            m = await asyncio.to_thread(library.resolve_tags, [tag])
        except LibraryError as e:
            raise HTTPException(502, str(e))
        return sorted(({"key": k, **v} for k, v in m["items"].items()), key=lambda x: (x.get("authors") or "", x.get("year") or ""))

    @app.get("/api/library/search")
    async def library_search(q: str = "", within: str = "", limit: int = 25):
        """Zotero search with /author: /year: /title: /scope: /type:. `within` = a context's id: only its items.
        /scope: (or the older /context:) names a Zotero tag (any case) or a scope by its name."""
        free, filters = library.parse_query(q.strip())
        if within:
            w = store.workspace(within) or _404()
            filters["keys"] = set(w["manifest"].get("items", {}))
        if filters.get("collection"):
            name = filters["collection"].strip().lstrip("#")
            ctx = next((w for w in store.workspaces() if w["title"].lower() == name.lower()), None)
            if ctx:
                keys = set(ctx["manifest"].get("items", {}))
                filters["keys"] = keys & filters["keys"] if "keys" in filters else keys
                filters.pop("collection")
            else:
                try:
                    tags = await quick(library.list_tags, name)
                    exact = next((t["tag"] for t in tags if t["tag"].lower() == name.lower()), None)
                    filters["collection"] = exact or (tags[0]["tag"] if len(tags) == 1 else name)
                except LibraryError:
                    pass
        if len(free) < 2 and not any(v for k, v in filters.items() if k != "keys") and "keys" not in filters:
            return []
        try:
            return await quick(library.search_items, free, max(1, min(limit, 100)), filters)
        except LibraryError as e:
            raise HTTPException(502, str(e))

    @app.get("/api/items/{key}/open")
    async def item_open(key: str, page: str = ""):
        """How to open an item: its file (PDF or EPUB) and the Zotero link that opens it in Zotero's reader,
        at the page for a PDF."""
        if not re.fullmatch(r"[A-Z0-9]{8}", key):
            _404()
        att = await asyncio.to_thread(library.attachment, key)
        info = {"title": "", "authors": "", "year": ""}
        try:
            info.update((await asyncio.to_thread(library.items_meta, [key])).get(key, {}))
        except LibraryError:
            pass   # Zotero isn't running: the file can still be shown, without its title
        if not att:
            return {"kind": None, "path": None, "zotero": f"zotero://select/library/items/{key}", **info}
        n = page if page.isdigit() else ""
        url = f"zotero://open-pdf/library/items/{att['key']}" + (f"?page={n}" if n and att["kind"] == "pdf" else "")
        if n and att["kind"] == "epub":
            # An EPUB has no pages: find the cited passage in the book and open the reader at it (an EPUB CFI).
            try:
                passage = await asyncio.to_thread(library.read_pages, key, int(n), int(n))
                cfi = await asyncio.to_thread(library.epub_cfi, att["path"], passage)
                if cfi:
                    url += "?cfi=" + urllib.parse.quote(cfi, safe="")
            except LibraryError:
                pass
        return {"kind": att["kind"], "path": att["path"], "zotero": url, **info}

    @app.get("/api/items/{key}/passage/{page}")
    async def item_passage(key: str, page: int, quote: str = ""):
        """The text at a citation's location, for a file there's no page picture of (an EPUB): {text, loc, of}. With
        the quotation, the location that holds it (0.42.4: an EPUB is read here; zotero-cli reads only PDFs)."""
        if not re.fullmatch(r"[A-Z0-9]{8}", key) or page < 0:
            _404()
        try:
            if not await asyncio.to_thread(library.attachment, key):
                raise HTTPException(404, "No PDF or EPUB is attached to this item in your library.")
            got = await asyncio.to_thread(library.epub_passage, key, page or 1, quote)
            if got is not None:
                return got
            return {"text": await asyncio.to_thread(library.read_pages, key, max(page, 1), max(page, 1)), "loc": max(page, 1), "of": 0}
        except HTTPException:
            raise
        except (LibraryError, Exception) as e:
            raise HTTPException(404, str(e))

    # ---------- the conversations' cache: checked against the saved records, rebuilt from them ----------

    def check_cache():
        """After launch: the cache against the saved records. What's missing is rebuilt from them (never the other way)."""
        try:
            v = store.verify()
            if v["messages_missing"] or v["conversations_missing"] or v["stale"]:
                log("cache.repair", f"The conversations' cache was missing {v['messages_missing']} message(s) and "
                    f"{v['conversations_missing']} conversation(s) that are saved, and showed {v['stale']} that had been deleted; "
                    "rebuilding it from the saved records", "warn")
                n = store.rebuild()
                after = store.verify()
                log("cache.repair", f"Rebuilt from {n} record(s); missing now: {after['messages_missing']} message(s), "
                    f"{after['conversations_missing']} conversation(s)", "warn" if after["messages_missing"] else "info")
            else:
                # technical: shown only with "Show technical events" (0.44.44: at every launch in plain Activity)
                log("cache.ok", conversations=v["conversations"], messages=v["messages"])
        except Exception as e:
            log("cache.check", f"Couldn't check the conversations' cache: {e}", "warn")

    threading.Thread(target=check_cache, daemon=True).start()
    threading.Thread(target=repair_contexts, daemon=True).start()
    try:   # an update started before a restart (hoopoe update) and still running: followed again (0.43.5)
        maint.adopt(refresh_all)
    except Exception as e:
        log("maintenance.adopt", f"Couldn't follow the running update: {type(e).__name__}: {e}", "warn")
    from . import zotero_watch
    if zotero_watch.start(zotero_changed):   # contexts made from tags follow Zotero as it changes (0.42.3)
        threading.Thread(target=zotero_changed, daemon=True).start()   # and what changed while Hoopoe was closed

    @app.post("/api/records/rebuild")
    async def records_rebuild():
        """File → Rebuild from Saved Records: the cache made again from the records (nothing saved is changed)."""
        n = await asyncio.to_thread(store.rebuild)
        v = await asyncio.to_thread(store.verify)
        log("cache.rebuild", f"Rebuilt the conversations from {n} saved record(s): {v['conversations']} conversations, "
            f"{v['messages']} messages")
        return {"records": n, **v}

    # ---------- principles: the researcher's standing stances, ranked, followed in every answer ----------

    def principles() -> list[dict]:
        return [p for p in (settings.get("principles") or []) if isinstance(p, dict) and (p.get("text") or "").strip()]

    def principles_text() -> str:
        ps = principles()
        if not ps:
            return ""
        lines = [f"{i + 1}. " + (f"{p['name'].strip()}: " if (p.get("name") or "").strip() else "") + f"{p['text'].strip()}"
                 for i, p in enumerate(ps)]
        return ("THE RESEARCHER'S PRINCIPLES, ranked: follow them in every answer; where two pull apart, the higher one wins "
                "(they give way only to the rules above):\n" + "\n".join(lines))

    @app.get("/api/principles")
    async def principles_get():
        return principles()

    @app.put("/api/principles")
    async def principles_put(body: list[dict]):
        clean = [{"id": str(p.get("id") or uuid.uuid4().hex[:8]), "name": str(p.get("name") or "").strip()[:80],
                  "text": str(p.get("text") or "").strip()[:600]} for p in body[:20] if isinstance(p, dict)]
        was = principles()
        settings.save(principles=[p for p in clean if p["text"]])
        journal.value(was, principles())
        log("principles", f"Principles saved ({len(principles())})")
        return principles()

    # ---------- a conversation's scope: the menu in the question box, and the ribbon's pull-down (0.44.68) ----------

    def notebooks() -> list[str]:
        """The notebooks Hoopoe reads, by name."""
        return [v for v in settings.get("vaults") or [settings.get("vault_name")] if v]

    def scope_of(ctx: list) -> tuple[dict | None, dict, dict]:
        """(the saved scope it starts from, that scope's sources, the conversation's own)."""
        w = next((x for x in (store.workspace(a["id"]) for a in ctx if a["type"] == "context") if x), None)
        base = clean_sources(ctx_view(w)["sources"]) if w else scopes.default()
        base["web"]["on"] = any(a["type"] == "web" for a in ctx)
        return w, base, next((a["sources"] for a in ctx if a["type"] == "own"), None) or base

    def last_asked(cid: str | None) -> float:
        return max((m["created"] for m in store.messages(cid) if m["role"] == "user"), default=0) if cid else 0

    def notes_read() -> dict:
        """{its notebook, a tab, its path: when it was edited}, as the Corpus last read them."""
        try:
            return {k: v[0] for k, v in json.loads((paths.index_conf_dir() / "notes.manifest").read_text()).items()}
        except (OSError, ValueError):
            return {}

    def scope_news(src: dict, cid: str | None) -> list:
        since = last_asked(cid)
        return scopes.news(src, since, scopes.Works(library.catalog, notebooks()), notes_read(), used_in(store.messages(cid))) if since else []

    def used_in(messages: list) -> set:
        """The works and notes the answers drew on (a note by its path, without its notebook)."""
        out, books = set(), notebooks()
        for m in messages:
            run = m.get("run") or {}
            out |= {s.get("key") for s in run.get("sources") or []}
            for n in run.get("notes") or []:
                book, _, path = str(n.get("path", "")).partition(":")
                out.add(path if path and book in books else n.get("path"))
        return out

    def scope_apply(ctx: list, op: dict, works) -> tuple[list, list]:
        """(the attachments with one change made to the scope, the change as it's reported)."""
        rest = [a for a in ctx if a["type"] not in SCOPE_PART]
        w, base, src = scope_of(ctx)
        web = [a for a in ctx if a["type"] == "web"]
        if "to" in op:
            new = store.workspace(op["to"]) if op["to"] else None
            now = [{"type": "context", "id": new["id"]}] if new else [{"type": "library"}, {"type": "vault"}]
            return rest + now + web, ["=", "scope", new["id"] if new else "", new["title"] if new else "Library and notebooks", None]
        kind, value = op["kind"], str(op["id"])
        name = {"all": "Whole library", "vault": "Notebooks", "web": "Web"}.get(kind) or ("#" + value.lstrip("#") if kind == "tag" else value if kind == "notebook" else works.label(value))
        n = {**src, "library": scopes.ordered(src["library"])}
        n, d = scopes.change(n, op["sign"], kind, value, name, works)
        if kind == "web":
            web = [{"type": "web"}] if op["sign"] == "+" else []
        now = [{"type": "context", "id": w["id"]}] if w else [{"type": "library"}, {"type": "vault"}]
        whole = {**base, "web": {**base["web"], "on": n["web"]["on"]}}      # the web is a switch, not an edit
        own = [] if scopes.same(n, whole, works) else [{"type": "own", "id": "own", "sources": n}]
        return rest + now + web + own, [op["sign"], kind, value, name, None if kind in ("vault", "web", "notebook") else abs(d)]

    def scope_do(ctx: list, ops: list, cid: str | None) -> list:
        """The changes made, one after the other, and kept with the conversation until its next question."""
        works = scopes.Works(library.catalog, notebooks())
        ch = next((a for a in ctx if a["type"] == "changes"), None)
        ctx = [a for a in ctx if a["type"] != "changes"]
        at = ch["at"] if ch else [a for a in ctx if a["type"] in SCOPE_PART]
        said = list(ch["ops"]) if ch else []
        for op in ops:
            ctx, one = scope_apply(ctx, op, works)
            lib = ("tag", "item", "all")
            said = [] if one[0] == "=" else [x for x in said if x[1:3] != one[1:3] and not (one[1] == "all" and x[1] in lib)]
            said.append(one)
        # A change that no longer makes a difference (removed, then added again) isn't one to report.
        what = lambda o: {"to": o[2]} if o[0] == "=" else {"sign": o[0], "kind": o[1], "id": o[2]}   # noqa: E731
        i = 0
        while len(said) > 1 and i < len(said):
            c = list(at)
            for o in said[:i] + said[i + 1:]:
                c, _ = scope_apply(c, what(o), works)
            if scopes.same(scope_of(c)[2], scope_of(ctx)[2], works):
                said.pop(i)
            else:
                i += 1
        a, b = scope_of(at), scope_of(ctx)
        if not last_asked(cid) or ((a[0] or {}).get("id") == (b[0] or {}).get("id") and scopes.same(a[2], b[2], works)):
            said = []      # nothing asked yet, or back to where it was: nothing to report
        return ctx + ([{"type": "changes", "id": "changes", "ops": said, "at": at}] if said else [])

    @app.post("/api/scope")
    async def scope_view(body: dict):
        """What the ribbon's pull-down shows of these attachments: the scope's name, its works, each under what brought
        it in, what was changed since the last question, and what changed by itself."""
        ctx, cid = clean_context(body.get("context")), body.get("conversation") or None

        def go():
            works = scopes.Works(library.catalog, notebooks())
            w, _, src = scope_of(ctx)
            ch = next((a for a in ctx if a["type"] == "changes"), None)
            man = scopes.manifest(src["library"], works)
            return {**scopes.view(src, works), "whole": bool(man.get("whole")), "keys": man["out"] if man.get("whole") else list(man["items"]), "from": w["id"] if w else "", "name": w["title"] if w else "Library and notebooks",
                    "edited": any(a["type"] == "own" for a in ctx), "ops": ch["ops"] if ch else [], "news": scope_news(src, cid)}
        try:
            return await quick(go)
        except LibraryError as e:
            raise HTTPException(502, str(e))

    @app.post("/api/scope/menu")
    async def scope_menu(body: dict):
        try:
            of = body.get("of")
            of = [(str(k), str(i)) for k, i in of[:200]] if isinstance(of, list) else None
            return await quick(lambda: scopes.menu(scope_of(clean_context(body.get("context")))[2], str(body.get("q") or "")[:200],
                                                   scopes.Works(library.catalog, notebooks()), of))
        except LibraryError as e:
            raise HTTPException(502, str(e))

    @app.post("/api/scope/change")
    async def scope_change(body: dict):
        """{context} with one thing added or removed ({sign, kind, id}), another saved scope ({to}), or one of the
        changes taken back ({drop: its place}). The app then saves it with the conversation."""
        ctx, cid = clean_context(body.get("context")), body.get("conversation") or None

        def go():
            if "drop" in body:
                ch = next((a for a in ctx if a["type"] == "changes"), None)
                if not ch:
                    return ctx
                ops = [{"to": o[2]} if o[0] == "=" else {"sign": o[0], "kind": o[1], "id": o[2]} for i, o in enumerate(ch["ops"]) if i != body["drop"]]
                return scope_do([a for a in ctx if a["type"] not in SCOPE_PART | {"changes"}] + ch["at"], ops, cid)
            if body.get("ops"):
                return scope_do(ctx, [{k: o.get(k) for k in ("sign", "kind", "id")} for o in body["ops"]
                                      if o.get("sign") in ("+", "-") and o.get("kind") in ("tag", "item")][:500], cid)
            if "to" in body:
                return scope_do(ctx, [{"to": str(body["to"] or "")}], cid)
            if body.get("sign") not in ("+", "-") or body.get("kind") not in ("all", "tag", "item", "vault", "notebook", "web"):
                raise HTTPException(400, "Not a change.")
            return scope_do(ctx, [{k: body.get(k) for k in ("sign", "kind", "id")}], cid)
        try:
            return {"context": await quick(go)}
        except LibraryError as e:
            raise HTTPException(502, str(e))

    @app.post("/api/contexts/{wid}/keep")
    async def scope_keep(wid: str, body: dict):
        """The conversation's own scope saved: into the saved scope it started from ("new": a new one with that name)."""
        ctx = clean_context(body.get("context"))
        w, _, src = scope_of(ctx)
        src = clean_sources(await asyncio.to_thread(lambda: scopes.plain(src, scopes.Works(library.catalog, notebooks()))))
        m = await asyncio.to_thread(resolve_sources, src)
        if wid == "new":
            title = str(body.get("title") or "").strip()[:80]
            if not title:
                raise HTTPException(400, "A scope needs a name.")
            wid = store.create_workspace(title, {"tags": [], "include": [], "exclude": [], "sources": src}, m)["id"]
        else:
            old = store.workspace(wid) or _404()
            store.update_workspace(wid, rule={**old["rule"], "sources": src}, manifest=m)
        return {"id": wid, "context": [a for a in ctx if a["type"] not in ("own", "context", "library", "vault")] + [{"type": "context", "id": wid}]}

    # ---------- undo and redo ----------

    @app.get("/api/undo")
    async def undo_state():
        return journal.state()

    @app.post("/api/undo")
    async def undo_step(body: dict):
        """Undoes the last thing done (redo: does the last thing undone again); with an id, that one."""
        did = journal.step(bool(body.get("redo")), body.get("id"))
        if did:
            log("redo" if body.get("redo") else "undo", ("Done again: " if body.get("redo") else "Undone: ") + did["name"].lower())
            for c in did["changed"]:      # a scope's works, by its rule as it is again: the library may have moved on
                ws = store.workspace(c["id"]) if c["table"] == "workspaces" else None
                if ws and ws["rule"].get("sources"):
                    try:
                        store.update_workspace(ws["id"], manifest=await asyncio.to_thread(resolve_sources, ws["rule"]["sources"]))
                    except LibraryError as e:
                        log("undo.scope", f"A scope's works weren't looked up again: {e}", "warn")
        return {"did": did, **journal.state()}

    # ---------- comments in an answer's margin (as in Google Docs): a passage, then a thread ----------

    def comments_skill() -> tuple[int, str]:
        """The comments skill: how long an answer to a comment is ("about N words" in it, else 200) and what it
        should do (the skill's text, its front matter and length line left out; nothing: the built-in guidance)."""
        sk = store.prompt("skill-comments")
        body = (sk or {}).get("body") or ""
        m = re.search(r"about\s+(\d+)\s+words", body, re.I)
        words = max(50, min(600, int(m.group(1)))) if m else 200
        guide = re.sub(r"(?s)^---.*?---\s*", "", body)
        guide = "\n".join(ln for ln in guide.splitlines() if not re.search(r"about\s+\d+\s+words", ln, re.I) and not ln.startswith("# ")).strip()
        return words, guide

    @app.get("/api/conversations/{cid}/comments")
    async def list_comments(cid: str):
        return store.comments(cid)

    @app.post("/api/conversations/{cid}/comments")
    async def create_comment(cid: str, body: dict):
        """A new comment on a passage of one of Hoopoe's answers; its first question comes with /ask."""
        mid = str(body.get("message_id") or "")
        quote = str(body.get("quote") or "").strip()[:4000]
        msg = next((m for m in store.messages(cid) if m["id"] == mid), None)
        if not msg or msg["role"] == "user":
            raise HTTPException(400, "Comments go on Hoopoe's answers.")
        if not quote:
            raise HTTPException(400, "Select the words to comment on first.")
        rid = "c_" + uuid.uuid4().hex[:12]
        store.append("comment.created", {"id": rid, "conversation_id": cid, "message_id": mid, "quote": quote,
                                         "start": int(body.get("start") or 0), "length": int(body.get("length") or len(quote))})
        return store.comment(rid)

    @app.post("/api/comments/{rid}/ask")
    async def ask_comment(rid: str, body: dict):
        """The researcher's question on a comment, then Hoopoe's answer, streamed: about the length the comments skill
        sets, written to its guidance (Configure → Skills → comments)."""
        c = store.comment(rid)
        if not c:
            raise HTTPException(404, "That comment is gone.")
        text = str(body.get("text") or "").strip()[:4000]
        if not text:
            raise HTTPException(400, "Write a question first.")
        mine = {"id": "e_" + uuid.uuid4().hex[:12], "role": "user", "text": text}
        store.append("comment.entry", {"comment_id": rid, "entry": mine})
        msgs = store.messages(c["conversation_id"])
        i = next((k for k, m in enumerate(msgs) if m["id"] == c["message_id"]), None)
        answer = msgs[i]["content"] if i is not None else ""
        question = next((m["content"] for m in reversed(msgs[:i]) if m["role"] == "user"), "") if i else ""
        thread = (store.comment(rid) or c)["thread"]
        words, comment_guide = comments_skill()

        async def gen():
            got = ""
            yield _sse({"type": "entry", "entry": mine})
            try:
                guide = "\n\n".join(x for x in (principles_text(), comment_guide) if x)
                async for piece in comment_stream(settings, c["quote"], answer, question, thread, words, guide):
                    got += piece
                    yield _sse({"type": "text", "text": piece})
                entry = {"id": "e_" + uuid.uuid4().hex[:12], "role": "hoopoe", "text": got.strip()}   # (until 0.44.44 "ibid", the old name; old replies keep it)
                store.append("comment.entry", {"comment_id": rid, "entry": entry})
                yield _sse({"type": "done", "entry": entry})
            except Exception as e:
                log("comment.error", f"A comment's answer failed: {e}", level="error")
                yield _sse({"type": "error", "text": f"Couldn't answer: {e}"})
        log("comment", f"Comment on {len(c['quote'])} characters")
        return StreamingResponse(gen(), media_type="text/event-stream")

    @app.patch("/api/comments/{rid}")
    async def update_comment(rid: str, body: dict):
        if not store.comment(rid):
            raise HTTPException(404, "That comment is gone.")
        if "resolved" in body:
            store.append("comment.resolved", {"id": rid, "resolved": bool(body["resolved"])})
        return store.comment(rid)

    @app.patch("/api/comments/{rid}/entries/{eid}")
    async def edit_comment_entry(rid: str, eid: str, body: dict):
        c = store.comment(rid)
        e = next((e for e in (c or {}).get("thread", []) if e["id"] == eid), None)
        if not e or e["role"] != "user":
            raise HTTPException(404, "Only your own words in a comment can be edited.")
        text = str(body.get("text") or "").strip()[:4000]
        if not text:
            raise HTTPException(400, "A comment can't be empty: delete it instead.")
        store.append("comment.edited", {"comment_id": rid, "entry_id": eid, "text": text})
        return store.comment(rid)

    @app.delete("/api/comments/{rid}")
    async def delete_comment(rid: str):
        if store.comment(rid):
            store.append("comment.deleted", {"id": rid})
        return {"ok": True}

    # ---------- Hoopoe's own sign-in to Claude (see claude_auth) ----------

    signin = claude_auth.SignIn()

    def auth_state() -> dict:
        tok = claude_auth.token()
        since = settings.get("claude_token_at") or 0
        out = {"source": "hoopoe" if tok else "claude-code", "signin": signin.status()}
        if tok and since:
            out |= {"since": since, "expires": since + claude_auth.YEAR,
                    "days_left": max(0, int((since + claude_auth.YEAR - time.time()) // 86400))}
        return out

    @app.get("/api/claude/auth")
    async def claude_auth_state():
        return await asyncio.to_thread(auth_state)

    @app.post("/api/claude/signin")
    async def claude_signin(body: dict | None = None):
        """Starts Claude's sign-in (your browser opens Claude's page); {"code"} passes on a code Claude's page shows."""
        if body and body.get("code"):
            signin.send(str(body["code"]))
            return signin.status()
        def done():
            settings.save(claude_token_at=int(time.time()))
            usage_cache["t"] = 0; usage_cache["until"] = 0; usage_cache["refusals"] = 0
            log("claude.signin", "Signed in to the AI model")
        return signin.start(settings.claude_cli, done)

    @app.get("/api/claude/signin")
    async def claude_signin_state():
        return signin.status()

    @app.delete("/api/claude/signin")
    async def claude_signin_cancel():
        signin.cancel()
        return signin.status()

    # ---------- whether each source can be used right now ----------

    @app.get("/api/sources/status")
    async def sources_status():
        """Library: Zotero answering on this Mac. Web: an internet connection. Vault: Obsidian's command line."""
        def check() -> dict:
            import socket
            import urllib.request
            out = {}
            try:
                urllib.request.urlopen("http://127.0.0.1:23119/connector/ping", timeout=1.5)
                out["library"] = {"ok": True}
            except Exception:
                out["library"] = {"ok": False, "why": "Zotero isn't running. Open Zotero to use your library."}
            try:
                socket.create_connection(("api.anthropic.com", 443), timeout=2).close()
                out["web"] = {"ok": True}
            except OSError:
                out["web"] = {"ok": False, "why": "No internet connection."}
            return out
        return await asyncio.to_thread(check)

    # ---------- what Hoopoe needs: the six things outside it, each checked, with the one fix (0.44.29) ----------

    needs_cache = {"t": 0.0, "out": None}

    @app.get("/api/needs")
    async def needs(fresh: bool = False):
        """The connections Hoopoe uses, in this order: Zotero, its Debug Bridge, Obsidian, Ollama, the AI model. Each
        {id, name, serves (the hover text), state (ok, warn: broken), says (broken: what you've lost; working: nothing), detail (more, on hover),
        fix: {label, action}}; one not in use is left out. Kept 30 seconds unless fresh."""
        if not fresh and needs_cache["out"] and time.time() - needs_cache["t"] < 30:
            return needs_cache["out"]
        import urllib.request
        conf = paths.index_conf_dir() / "index.conf"
        c = await asyncio.to_thread(_read_shell_conf, conf, ["OCR_ENABLED", "OCR_ENGINE", "EMBED_MODEL"]) if conf.exists() else {}

        def item(id_, name, serves, state, says, label="", action="", detail=""):
            return {"id": id_, "name": name, "serves": serves, "state": state, "says": says, "detail": detail,
                    "fix": {"label": label, "action": action} if label else None}

        def zotero():
            try:
                urllib.request.urlopen("http://127.0.0.1:23119/connector/ping", timeout=1.5)
                return item("zotero", "Library", "Zotero", "ok", "")
            except Exception:
                return item("zotero", "Library", "Zotero", "warn", "Can't open your library", "Open Zotero", "open:org.zotero.zotero|Zotero")

        def bridge(zotero_up: bool):
            name, serves = "Debug Bridge", "Writes Hoopoe's tags into Zotero"
            if not any(settings.get(k) for k in ("zotero_tags", "misread_tagging", "read_tagging")):
                return item("bridge", name, serves, "off", "")
            tok, _ = zotero_tags.token(settings)
            if not tok:
                return item("bridge", name, serves, "warn", "Can't write tags: no token", "Add Token…", "settings:corpus")
            if not zotero_up:
                return item("bridge", name, serves, "warn", "Can't write tags")
            try:
                ok = zotero_tags.run("return JSON.stringify({ok: 1+1})", tok, 5)
                if isinstance(ok, dict) and ok.get("ok") == 2:
                    return item("bridge", name, serves, "ok", "")
                return item("bridge", name, serves, "warn", "Can't write tags", "Settings…", "settings:corpus")
            except zotero_tags.BridgeError as e:
                return item("bridge", name, serves, "warn", "Can't write tags: token refused", "New Token…", "settings:corpus", detail=str(e)[:160])

        def obsidian():
            name, serves = "Notebooks", "Obsidian"
            chosen = settings.get("vaults") or []
            if not chosen:
                return item("obsidian", name, serves, "off", "")
            if not vault.cli():
                return item("obsidian", name, serves, "warn", "Can't read your notebooks", "Open Obsidian", "open:md.obsidian|Obsidian",
                            detail="Turn it on in Obsidian: Settings → General → Command line interface.")
            try:
                vault.vaults()
                return item("obsidian", name, serves, "ok", "")
            except vault.VaultError as e:
                if re.search(r"unable to find obsidian|not running|ECONNREFUSED", str(e), re.I):
                    return item("obsidian", name, serves, "warn", "Can't read your notebooks", "Open Obsidian", "open:md.obsidian|Obsidian")
                return item("obsidian", name, serves, "warn", "Can't read your notebooks", "Open Obsidian", "open:md.obsidian|Obsidian", detail=str(e)[:160])

        def ollama():
            name, serves, model = "Search by meaning", "Ollama", c.get("EMBED_MODEL") or "bge-m3"
            try:
                tags = json.loads(urllib.request.urlopen("http://127.0.0.1:11434/api/tags", timeout=1.5).read())
            except Exception:
                return item("ollama", name, serves, "warn", "Can't search by meaning", "Open Ollama", "open:com.electron.ollama|Ollama")
            have = {m.get("name", "").split(":")[0] for m in tags.get("models", [])}
            if model.split(":")[0] not in have:
                return item("ollama", name, serves, "warn", f"Can't search by meaning: {model} is missing", detail=f"Run: ollama pull {model}")
            return item("ollama", name, serves, "ok", "")

        def claude():
            name, serves = "AI model", "Writes the answers"
            if _fake():
                return item("claude", name, serves, "ok", "")
            if not settings.claude_cli:
                return item("claude", name, serves, "warn", "Can't answer: Claude Code is missing")
            a = auth_state()
            if a["source"] == "claude-code":
                return item("claude", name, serves, "ok", "")
            left = a.get("days_left")
            if left is not None and left <= 0:
                return item("claude", name, serves, "warn", "Can't answer: signed out", "Sign In…", "signin")
            if left is not None and left <= 14:
                return item("claude", name, serves, "warn", f"Sign-in ends in {left} day{'' if left == 1 else 's'}", "Sign In Again…", "signin")
            return item("claude", name, serves, "ok", "")

        z, o, ol, cl = await asyncio.gather(*(asyncio.to_thread(f) for f in (zotero, obsidian, ollama, claude)))
        b = await asyncio.to_thread(bridge, z["state"] == "ok")
        # what isn't used isn't shown (OCR isn't a connection: its problems are in the update's log)
        out = {"items": [x for x in (z, b, o, ol, cl) if x["state"] != "off"], "checked": time.time()}
        needs_cache.update(t=time.time(), out=out)
        return out

    @app.patch("/api/contexts/{wid}")
    async def rename_workspace(wid: str, body: Rename):
        store.workspace(wid) or _404()
        t = body.title.strip()[:80]
        if not t:
            raise HTTPException(400, "A scope needs a name.")
        store.update_workspace(wid, title=t)
        return {"ok": True, "title": t}

    @app.delete("/api/contexts/{wid}")
    async def delete(wid: str, conversation: str = ""):
        store.workspace(wid) or _404()
        store.delete_workspace(wid)
        c = store.conversation(conversation) if conversation else None
        if c:      # the conversation on screen lets go of it; the others name it as deleted
            store.update_conversation(conversation, context=[a for a in c["context"] if (a["type"], a.get("id")) != ("context", wid)])
        return {"ok": True}

    @app.get("/api/contexts/{wid}/items")
    async def ws_items(wid: str):
        ws = store.workspace(wid) or _404()
        m = ws["manifest"]
        src = (ws["rule"].get("sources") or {}).get("library") or {}
        rule = {**ws["rule"], "tags": [r[2] for r in src.get("rules", []) if r[:2] == ["+", "tag"]]} if src else ws["rule"]
        return {"rule": rule, "whole": bool(m.get("whole")), "items": [{"key": k, **v} for k, v in m.get("items", {}).items()],
                "excluded": [{"key": k, **v} for k, v in m.get("excluded", {}).items()]}

    # ---------- conversations ----------

    @app.patch("/api/conversations/{cid}")
    async def update_conv(cid: str, body: ConvUpdate):
        store.conversation(cid) or _404()
        fields = {k: v for k, v in body.model_dump().items() if v is not None}
        if "title" in fields:
            fields["title"] = fields["title"].strip()[:60] or "Untitled"
        named = (store.conversation(cid).get("controls") or {}).get("named")
        if "controls" in fields:   # a name the researcher gave stays theirs
            fields["controls"] = clean_controls({**fields["controls"], "named": named})
        if "title" in fields:      # renamed by hand: Hoopoe no longer retitles it
            fields["controls"] = clean_controls({**(fields.get("controls") or store.conversation(cid).get("controls") or {}), "named": True})
        if "context" in fields:
            fields["context"] = clean_context(fields["context"])
        if "deleted" in fields:
            fields["deleted"] = time.time() if fields["deleted"] else 0
            log("conversation.trash" if fields["deleted"] else "conversation.restore",
                ("Moved to the trash" if fields["deleted"] else "Restored from the trash") + f": “{store.conversation(cid)['title']}”")
        if fields:
            store.update_conversation(cid, **fields)
        return {"ok": True, **({"deleted": fields["deleted"]} if "deleted" in fields else {})}

    @app.delete("/api/conversations/{cid}")
    async def purge_conv(cid: str):
        c = store.conversation(cid) or _404()
        store.purge_conversation(cid)
        log("conversation.purge", f"Deleted for good: “{c['title']}”")
        return {"ok": True}

    @app.post("/api/trash/empty")
    async def empty_trash():
        ids = [c["id"] for c in store.all_conversations() if c.get("deleted")]
        for cid in ids:
            store.purge_conversation(cid)
        log("trash.empty", f"Emptied the trash ({len(ids)} conversation{'s' if len(ids) != 1 else ''})")
        return {"ok": True, "n": len(ids)}

    def purge_expired():
        ids = store.trash_expired(30)
        for cid in ids:
            store.purge_conversation(cid)
        if ids:
            log("trash.expire", f"{len(ids)} conversation{'s' if len(ids) != 1 else ''} left the trash after 30 days")

    purge_expired()

    # ---------- Claude plan usage (what Claude Code's /usage shows) ----------

    # Anthropic rate-limits this endpoint hard, so: one request per 10 minutes at most (a click, or an answer, after
    # 2 minutes); the last good reading kept, across restarts too, and shown when a request fails; after a refusal, a
    # wait that doubles each time (5 minutes to an hour), also kept across restarts (each launch used to ask again).
    usage_file = Path(settings["data_dir"]) / "usage.json"
    usage_cache = {"t": 0, "v": None, "good": None, "until": 0, "refusals": 0}
    try:
        usage_cache.update({k: v for k, v in json.loads(usage_file.read_text()).items() if k in ("good", "until", "refusals", "t")})
    except (OSError, ValueError):
        pass

    def save_usage():
        try:
            usage_file.write_text(json.dumps({k: usage_cache[k] for k in ("good", "until", "refusals", "t")}))
        except OSError:
            pass

    def claude_token() -> str:
        try:
            # The first time, macOS asks whether to allow this; give the person time to click "Always Allow".
            p = subprocess.run(["security", "find-generic-password", "-s", "Claude Code-credentials", "-w"],
                               capture_output=True, text=True, timeout=90)
            if p.returncode == 0 and p.stdout.strip():
                return json.loads(p.stdout)["claudeAiOauth"]["accessToken"]
        except (FileNotFoundError, subprocess.TimeoutExpired, ValueError, KeyError):
            pass
        f = Path.home() / ".claude" / ".credentials.json"
        if f.exists():
            try:
                return json.loads(f.read_text())["claudeAiOauth"]["accessToken"]
            except (ValueError, KeyError):
                pass
        return ""

    def renew_claude_code() -> bool:
        """Claude Code renews its own sign-in when it runs: one tiny question with its own sign-in (not Hoopoe's),
        at most every 6 hours. A few tokens of Haiku, against the usage it then lets Hoopoe read."""
        if time.time() - usage_cache.get("renewed", 0) < 6 * 3600 or not settings.claude_cli:
            return False
        usage_cache["renewed"] = time.time()
        env = {k: v for k, v in os.environ.items() if k not in ("CLAUDE_CODE_OAUTH_TOKEN", "ANTHROPIC_API_KEY")}
        try:
            p = subprocess.run([settings.claude_cli, "-p", "Reply with OK.", "--model", "haiku"], capture_output=True,
                               text=True, timeout=90, env=env, stdin=subprocess.DEVNULL)
            log("usage.renew", f"Renewed Claude Code's sign-in to read usage (exit {p.returncode})")
            return p.returncode == 0
        except (OSError, subprocess.TimeoutExpired) as e:
            log("usage.renew", f"Couldn't renew Claude Code's sign-in: {e}", "warn")
            return False

    def fetch_usage() -> dict:
        """The plan's usage. Only Claude Code's own sign-in can read it: Hoopoe's (a `claude setup-token` token) is
        made for answering only, and Anthropic refuses it here ("scope requirement user:profile"). Claude Code's
        lapses when Claude Code itself doesn't run (Hoopoe answers with its own), so when it has, Claude Code is run
        once, briefly, to renew it."""
        import urllib.error
        import urllib.request
        tok = claude_token()
        if not tok:
            return {"error": "Usage is read with Claude Code's own sign-in, and there is none on this Mac. In Terminal, "
                             "run claude and sign in (/login); Hoopoe's sign-in can't read usage."}
        tokens = [("Claude Code's sign-in", tok)]
        errors, refused = [], False
        for name, tok in tokens:
            req = urllib.request.Request("https://api.anthropic.com/api/oauth/usage",
                                         headers={"Authorization": f"Bearer {tok}", "anthropic-beta": "oauth-2025-04-20",
                                                  "User-Agent": "hoopoe"})
            try:
                with urllib.request.urlopen(req, timeout=10) as r:
                    d = json.loads(r.read().decode())
                break
            except urllib.error.HTTPError as e:
                if e.code == 429:   # this sign-in is refused for now: the other may not be
                    refused = True
                    try:
                        wait = int(e.headers.get("retry-after") or 0)
                    except ValueError:
                        wait = 0
                    errors.append(f"{name}: asked to wait" + (f" {wait} s" if wait else ""))
                    usage_cache["retry_after"] = max(usage_cache.get("retry_after", 0), wait)
                    continue
                body = ""
                try:
                    body = e.read().decode()[:200]
                except Exception:
                    pass
                if e.code == 401 and renew_claude_code() and (fresh := claude_token()) and fresh != tok:
                    tok = fresh
                    tokens.append(("Claude Code's renewed sign-in", fresh))   # once more, with the new token
                    continue
                errors.append(f"{name}: HTTP {e.code}" + (" (expired; renewing it failed)" if e.code == 401 else f" ({body})" if body else ""))
            except Exception as e:
                errors.append(f"{name}: {e}")
        else:
            log("usage.failed", "Couldn't read the plan's usage: " + "; ".join(errors), "warn")
            if refused:
                n = usage_cache["refusals"] = usage_cache["refusals"] + 1
                wait = max(usage_cache.pop("retry_after", 0), min(3600, 300 * 2 ** (n - 1)))
                usage_cache["until"] = time.time() + wait
                at = time.strftime("%-I:%M %p", time.localtime(usage_cache["until"]))
                return {"error": f"Anthropic's usage service asked Hoopoe to wait; it will ask again at {at}."}
            return {"error": "Couldn't read your plan's usage. " + "; ".join(errors)}
        usage_cache["refusals"] = 0
        def stamp(iso):
            # Epoch seconds, so the app needn't parse the ISO string (it has microseconds, which macOS's parser refuses).
            try:
                from datetime import datetime
                return datetime.fromisoformat(str(iso).replace("Z", "+00:00")).timestamp() if iso else None
            except ValueError:
                return None

        pick = lambda k: {"used": round(float((d.get(k) or {}).get("utilization") or 0), 1), "resets_at": (d.get(k) or {}).get("resets_at"),
                          "resets_ts": stamp((d.get(k) or {}).get("resets_at"))} if d.get(k) else None
        return {"session": pick("five_hour"), "week": pick("seven_day")}

    @app.get("/api/usage")
    async def usage(force: bool = False):
        now = time.time()
        age = now - usage_cache["t"]
        waiting = now < usage_cache["until"]
        due = (age > 600 or (force and age > 120)) and not waiting
        if due:
            v = await asyncio.to_thread(fetch_usage)
            usage_cache["t"] = now
            if "error" not in v:
                usage_cache["good"] = {**v, "at": now}
            usage_cache["v"] = v
            save_usage()
        v = usage_cache["v"]
        if v is None and waiting:
            at = time.strftime("%-I:%M %p", time.localtime(usage_cache["until"]))
            v = {"error": f"Anthropic's usage service asked Hoopoe to wait; it will ask again at {at}."}
        if (v is None or "error" in v) and usage_cache["good"]:   # the last good reading, marked as such
            g = usage_cache["good"]
            v = {**g, "stale": (v or {}).get("error") or "", "as_of": g.get("at")}
        return v or {"error": "No usage read yet."}

    @app.get("/api/conversations/{cid}/messages")
    async def messages(cid: str):
        store.ingest()
        ms = store.messages(cid)
        told = [i for i, m in enumerate(ms) if m["role"] == "user" and (m["run"] or {}).get("news")]
        if told:
            def go():
                works = scopes.Works(library.catalog, notebooks())
                for i in told:
                    run = ms[i]["run"]
                    run["news"] = scopes.still(run["news"], scope_of(clean_context(run.get("context")))[2], works, used_in(ms[:i]))
            try:
                await quick(go)
            except LibraryError:
                pass
        return ms

    # =====================================================================
    # conversations with a Context: what each conversation may draw on
    # =====================================================================

    att_dir = Path(settings["sync_dir"]) / "attachments"
    KINDS = {"context", "collection", "library", "web", "vault", "note", "conversation", "prompt", "file", "brief", "memory", "own", "changes"}
    SCOPE_PART = {"context", "own", "library", "vault", "web", "collection"}   # what of a conversation's attachments is its scope

    def clean_context(ctx: list) -> list:
        out, seen = [], set()
        for a in ctx or []:
            if not isinstance(a, dict) or a.get("type") not in KINDS:
                continue
            if a["type"] == "own":
                a = {"type": "own", "id": "own", "sources": clean_sources(a.get("sources") or {})}
            elif a["type"] == "changes":
                ops = [[str(x)[:300] if x is not None and i < 4 else x if isinstance(x, int) else None for i, x in enumerate(op[:5])]
                       for op in a.get("ops") or [] if isinstance(op, list) and len(op) >= 5 and op[0] in ("+", "-", "=")][:60]
                a = {"type": "changes", "id": "changes", "ops": ops,
                     "at": [x for x in clean_context(a.get("at") or []) if x["type"] in SCOPE_PART]}
            else:
                a = {k: v for k, v in a.items() if k in ("type", "id", "path", "title", "name", "text")}
            if a["type"] == "brief":   # the conversation's description, as the researcher wrote it
                a = {"type": "brief", "id": "brief", "text": str(a.get("text") or "")[:4000]}
            key = (a["type"], a.get("id") or a.get("path") or "")
            if key not in seen:
                seen.add(key)
                out.append(a)
        return out

    def file_text(fid: str) -> str:
        f = att_dir / f"{fid}.txt"
        return f.read_text(encoding="utf-8", errors="replace") if re.fullmatch(r"[\w-]+", fid or "") and f.exists() else ""

    def conv_full(cid: str, limit: int = 24000) -> str:
        c = store.conversation(cid)
        if not c:
            return ""
        parts = [f"Conversation “{c['title']}”:"]
        for m in store.messages(cid):
            parts.append(("Researcher: " if m["role"] == "user" else "Hoopoe: ") + m["content"])
        return "\n\n".join(parts)[:limit]

    def conv_excerpt(cid: str) -> str:
        msgs, c = store.messages(cid), store.conversation(cid)
        if not c or not msgs:
            return ""
        q = next((m["content"] for m in msgs if m["role"] == "user"), "")
        a = next((m["content"] for m in reversed(msgs) if m["role"] == "assistant"), "")
        return f"- “{c['title']}” (id {cid}, {len(msgs)} messages). First question: {q[:300]} … Latest answer: {a[:500]}"

    def build_context(ctx: list, cid: str | None, question: str) -> dict:
        """Turns a conversation's attachments into what the engine gets: scope, items, text, tools."""
        items, mems, extra, readers, labels = {}, [], [], {}, []
        # A deleted scope is no scope: the library and notebooks, as the conversation says (0.44.65: nothing at all).
        ctx_ids = [a["id"] for a in ctx if a["type"] == "context" and store.workspace(a["id"])]
        # Your notebooks and your library are always there (0.36); a saved scope decides them instead, and a scope the
        # conversation changed for itself (0.44.68, "own") decides before either.
        own = next((a["sources"] for a in ctx if a["type"] == "own"), None)
        has = {a["type"] for a in ctx} - ({"library", "vault", "collection"} if own else set()) | (set() if ctx_ids or own else {"library", "vault"})
        others = [c for c in store.all_conversations() if c["id"] != cid]
        readable = set()
        spec = {"exclude": set(), "vaults": [], "vault_in": [], "vault_out": [], "web_in": [], "web_out": [], "folder": None}

        def take(src: dict, m: dict) -> None:
            """The library, notebooks, web and folder, each whole or curated with + and −."""
            nonlocal has
            if (src.get("library") or {}).get("on"):
                if m.get("whole"):
                    has = has | {"library"}
                else:
                    items.update(m.get("items", {}))
                spec["exclude"] |= set(m.get("out", []))
            v = src.get("vault") or {}
            if v.get("on"):
                has = has | {"vault"}
                for s, k, val, *_ in v.get("rules", []):
                    if k == "vault" and s == "+":
                        spec["vaults"].append(val)
                        spec["vault_in"].append(val)
                    elif k == "vault":
                        spec["vault_out"].append(val)
                    elif k == "folder":
                        spec["vault_in" if s == "+" else "vault_out"].append(val.strip("/"))
            wb = src.get("web") or {}
            if wb.get("on"):   # its sites, used when the web switch is on: the switch alone turns the web on or off
                for s, k, val, *_ in wb.get("rules", []):
                    spec["web_in" if s == "+" else "web_out"].append(val)
            fo = src.get("folder") or {}
            if fo.get("on") and fo.get("path"):
                spec["folder"] = {"path": fo["path"], "rules": [tuple(r[:3]) for r in fo.get("rules", [])]}
                has = has | {"folder"}

        if own:
            take(own, resolve_sources(own))
        for wid in ctx_ids:
            w = store.workspace(wid)
            labels.append(w["title"])
            if own:
                pass
            elif w["rule"].get("sources"):
                take(w["rule"]["sources"], w["manifest"])
            else:
                items.update(w["manifest"].get("items", {}))
            mems += store.memories(wid, include_archived=False)
            linked = [c for c in others if any(a.get("type") == "context" and a.get("id") == wid for a in c["context"])][:12]
            if linked:
                extra.append(f"EARLIER CONVERSATIONS IN THE SCOPE “{w['title']}” (read any in full with read_conversation):\n"
                             + "\n".join(filter(None, (conv_excerpt(c["id"]) for c in linked))))
                readable.update(c["id"] for c in linked)
        cols = [a["id"] for a in ctx if a["type"] == "collection" and a.get("id")] if not own else []
        if cols:  # Zotero tags, called collections in Hoopoe.
            try:
                m = library.resolve_tags(cols)
                items.update(m["items"])
                labels.append("collection" + ("s " if len(cols) > 1 else " ") + ", ".join(cols))
            except LibraryError as e:
                extra.append(f"(The collections {', '.join(cols)} couldn't be read: {e})")
        conv_atts = [a for a in ctx if a["type"] == "conversation"]
        if conv_atts:
            extra.append("CONVERSATIONS THE RESEARCHER ATTACHED (read any in full with read_conversation):\n"
                         + "\n".join(filter(None, (conv_excerpt(a["id"]) for a in conv_atts))))
            readable.update(a["id"] for a in conv_atts)
        if cid:
            mems += store.memories(cid, include_archived=False)
        # What was noted in the other conversations it reads ("memory": added alone, before 0.44.67).
        for a in ctx:
            if a["type"] in ("memory", "conversation") and a.get("id"):
                mems += store.memories_of_conversation(a["id"])
        if readable:
            readers["conversation"] = lambda x: conv_full(x) if x in readable else ""
        notes_txt = []
        for a in ctx:
            if a["type"] == "note" and a.get("path"):
                try:  # read through Obsidian's command line, not from the folder
                    body = vault.read(a["path"], settings.get("vault_name") or "")
                    notes_txt.append(f"[[{a.get('title') or Path(a['path']).stem}]] ({a['path']}):\n" + body[:8000])
                except vault.VaultError as e:
                    notes_txt.append(f"[[{a.get('title') or a['path']}]]: couldn't be read ({e})")
        if notes_txt:
            extra.append("OBSIDIAN NOTES THE RESEARCHER ATTACHED (the researcher's own writing, not literature; cite as [[Note title]]):\n\n"
                         + "\n\n---\n\n".join(notes_txt))
        files = [a for a in ctx if a["type"] == "file"]
        blocks = []
        for a in files:
            t = file_text(a.get("id", ""))
            if t:
                blocks.append(f"File “{a.get('name')}” (id {a['id']}, {len(t)} characters"
                              + (", first 12,000 shown; read_file for more" if len(t) > 12000 else "") + f"):\n{t[:12000]}")
        if blocks:
            extra.append("FILES THE RESEARCHER ATTACHED (cite as (file: name)):\n\n" + "\n\n---\n\n".join(blocks))
            ok_ids = {a["id"] for a in files}
            readers["file"] = lambda fid, start=0: (file_text(fid)[start:start + 20000] if fid in ok_ids else "")
        for a in ctx:
            if a["type"] == "brief" and a.get("text", "").strip():
                extra.append("WHAT THE RESEARCHER SAID THIS CONVERSATION IS FOR:\n" + a["text"].strip())
        if spec["web_in"] or spec["web_out"]:
            extra.append("WEB SEARCH IN THIS SCOPE: " + ("search only these sites (use site: in your queries): " + ", ".join(spec["web_in"]) + ". " if spec["web_in"] else "")
                         + ("never use or cite these sites: " + ", ".join(spec["web_out"]) + "." if spec["web_out"] else ""))
        if spec["folder"]:
            fo = spec["folder"]
            readers["folder"] = fo
            extra.append(f"A FOLDER OF THE RESEARCHER'S FILES is part of this scope ({fo['path']}): search it with search_folder, "
                         "read a file with read_folder_file. Cite as (folder: relative/path).")
        for a in ctx:
            if a["type"] == "prompt":
                pr = store.prompt(a.get("id", ""))
                if pr:
                    extra.append(f"INSTRUCTIONS FROM THE RESEARCHER — “{pr['name']}” (follow them unless they conflict with the rules above):\n{pr['body']}")
        # The web adds to the library's part, never widens it (until 0.44.65, with the web on a narrowed scope searched
        # the whole library, and one without the library did too).
        scope = "workspace" if "library" not in has else "web" if "web" in has else "library"
        lib_ctx = own["library"]["on"] if own else any((store.workspace(w) or {}).get("rule", {}).get("sources", {"library": {"on": True}}).get("library", {}).get("on")
                      for w in ctx_ids)
        zotero = bool("library" in has or lib_ctx or cols)
        if "library" in has:
            labels.insert(0, "Library")
        if "vault" in has:
            labels.append("Vault")
        ws = {"id": ctx_ids[0] if ctx_ids else (cid or "conversation"), "title": " + ".join(labels) or "this conversation",
              "manifest": {"tags": [], "items": items}, "rule": {}, "defaults": {},
              "web": "web" in has, "exclude": sorted(spec["exclude"]), "vaults": spec["vaults"], "vault_in": spec["vault_in"], "vault_out": spec["vault_out"]}
        return {"ws": ws, "scope": scope, "notes": "vault" in has,
                "notes_only": has <= {"vault", "note", "prompt", "file", "conversation", "brief", "context", "own", "folder"} and "vault" in has and not zotero,
                "extra": "\n\n".join(([principles_text()] if principles_text() else []) + extra), "readers": readers, "no_library": not zotero,
                "brief": brief(mems, question), "memory_home": ctx_ids[0] if ctx_ids else cid}

    @app.get("/api/conversations")
    async def all_convs():
        store.ingest()
        return store.all_conversations()

    @app.get("/api/conversations/search")
    async def conv_search(q: str = ""):
        return store.search_all(q.strip()) if q.strip() else []

    @app.delete("/api/conversations/{cid}/messages/{mid}")
    async def message_remove(cid: str, mid: str):
        """Regenerate: the conversation's last answer goes (the question stays, and is asked again)."""
        msgs = store.messages(cid)
        if not msgs or msgs[-1]["id"] != mid or msgs[-1]["role"] != "assistant":
            raise HTTPException(400, "Only the last answer can be regenerated.")
        store.remove_message(mid)
        return {"ok": True, "question": next((m["content"] for m in reversed(msgs) if m["role"] == "user"), "")}

    @app.get("/api/conversations/{cid}/memory")
    async def conv_memory(cid: str):
        c = store.conversation(cid) or _404()
        out = []
        for a in c["context"]:
            if a.get("type") == "context":
                out += store.memories(a["id"])
        return out + store.memories(cid)

    async def relate_turn(cid: str, skill: dict, asked: str):
        """The note-relate skill, as a turn of the conversation: the answers so far, related passage by passage to the
        researcher's notes, each connection with a link verb and a reason. The notes are raw material to develop, not
        sources to cite: the turn says which notes this conversation could develop, and how."""
        t0 = time.time()
        yield _sse({"type": "conversation", "id": cid})
        msgs = [m for m in store.messages(cid) if m["role"] == "assistant"]
        passages = []
        for m in msgs[-6:]:
            for para in re.split(r"\n\s*\n", m["content"]):
                t = para.strip()
                if len(t) > 120 and not t.startswith(("#", "Sources", "**Sources", "- **", "> ")):
                    passages.append({"message_id": m["id"], "text": t[:1500]})
        passages = passages[-14:]
        store.add_message(cid, "user", asked, {"skill": skill_slug(skill["name"])})
        found, err = [], ""
        if not passages:
            err = "Nothing to relate yet: ask a question first."
        else:
            yield _sse({"type": "status", "text": f"Relating {len(passages)} passages to your notebooks…"})
            try:
                found = await note_relate(settings, library, passages, [v for v in (settings.get("vaults") or []) if v],
                                          settings.get("vault_name") or "")
            except Exception as e:
                log("note_relate.error", f"/note-relate failed: {e}", "error")
                err = f"Couldn't relate notes: {e}"
        if err:
            answer = err
        elif not found:
            answer = "No strong connections between this conversation and your notebooks yet."
        else:
            lines = []
            for f in found:
                q = f["quote"] if len(f["quote"]) <= 160 else f["quote"][:157].rsplit(" ", 1)[0] + "…"
                lines.append(f"- “{q}” *{f['verb']}* [[{f['note']['title']}]]. {f['why']}".rstrip())
            answer = ("Where this conversation meets your notebooks (read each as: the passage *verb* the note):\n\n"
                      + "\n".join(lines))
        notes = list({f["note"]["path"]: {"path": f["note"]["path"], "title": f["note"]["title"]} for f in found}.values())
        run = {"sources": [], "notes": notes, "log": [], "skill": "note-relate", "duration_s": round(time.time() - t0, 1)}
        mid = store.add_message(cid, "assistant", answer, run)["id"]
        log("note_relate", f"/note-relate: {len(found)} connection{'s' if len(found) != 1 else ''} to notes", conversation=cid)
        yield _sse({"type": "done", "answer": answer, "run": run, "message_id": mid})

    @app.post("/api/ask")
    async def ask_conv(body: AskConv):
        q = body.question.strip()
        if not q:
            raise HTTPException(400, "Empty question.")
        if body.depth not in DEPTHS or body.language not in LANGUAGES or body.length not in LENGTHS:
            raise HTTPException(400, "Unknown depth, language or length.")
        cid = body.conversation_id if body.conversation_id and store.conversation(body.conversation_id) else None
        controls = {"depth": body.depth, "language": body.language, "length": body.length, "voice": body.voice,
                    "model": body.model if body.model in MODELS else "", "effort": body.effort if body.effort in EFFORTS else ""}
        changed = []
        vm = re.match(r"^/voice(?::\s*|\s+)(\S+)\s*", q, re.I)
        if vm:  # "/voice deleuze …" (the old "/voice:deleuze" still works): the conversation's voice from this question on
            slug = vm.group(1).lower()
            if slug in ("neutral", "none", "off"):
                controls["voice"] = ""
            else:
                v = store.voice(slug)
                if not v:
                    raise HTTPException(400, f"No voice “{slug}”. Voices: {', '.join(x['slug'] for x in store.voices()) or 'none yet'}.")
                controls["voice"] = v["id"]
            q = q[vm.end():].strip()
            changed = ["voice"]
            if not q:
                raise HTTPException(400, "Add a question after the voice.")
        skill = None
        q_raw = q
        sm = re.match(r"^/([a-z0-9][a-z0-9-]*)\b\s*", q, re.I)
        if sm and sm.group(1).lower() != "voice":   # "/compass", "/note-relate": a skill for this question only
            skill = next((p for p in store.prompts() if skill_slug(p.get("name", "")) == sm.group(1).lower()), None)
            if not skill:
                names = ", ".join("/" + skill_slug(p.get("name", "")) for p in store.prompts()) or "none yet"
                raise HTTPException(400, f"No skill “/{sm.group(1)}”. Skills: {names}.")
            q = q[sm.end():].strip() or skill.get("ask") or ""
            if skill.get("kind") in ("relate", "annotate"):
                if not cid:
                    raise HTTPException(400, f"/{skill_slug(skill['name'])} relates a conversation to your notebooks: use it in one.")
                return StreamingResponse(relate_turn(cid, skill, q_raw), media_type="text/event-stream",
                                         headers={"Cache-Control": "no-cache", "X-Accel-Buffering": "no"})
            if not q:
                raise HTTPException(400, f"Add a question after /{skill_slug(skill['name'])}.")
        voice = store.voice(controls["voice"]) if controls.get("voice") else None
        if controls.get("voice") and not voice:
            controls["voice"] = ""   # a deleted voice
        # The conversation's settings are defaults: "elaborate", "briefly" and the like change this answer only.
        saved_controls = dict(controls)
        controls, once = infer_controls(q, controls)
        if not cid:
            cid = store.create_conversation("", fallback_title(q))["id"]
            store.update_conversation(cid, context=clean_context(body.context) or [{"type": "library"}])
        full = clean_context(store.conversation(cid)["context"])
        ctx = [a for a in full if a["type"] != "changes"]
        store.update_conversation(cid, controls=clean_controls({**saved_controls, "named": ((store.conversation(cid) or {}).get("controls") or {}).get("named")}))
        t_ctx = time.time()
        asked = [m["run"] for m in store.messages(cid) if m["role"] == "user" and isinstance(m.get("run"), dict)]
        there = lambda i: i != cid and (c := store.conversation(i)) and not c["deleted"]
        named = [i for i in dict.fromkeys(str(i) for i in body.conversations) if there(i)][:10]
        convs = dict.fromkeys(named + [i for r in asked for i in (r.get("conversations") or []) if there(i)])
        have = {a.get("id") for a in ctx if a["type"] == "conversation"}
        bc = await asyncio.to_thread(build_context, ctx + [{"type": "conversation", "id": i} for i in convs if i not in have], cid, q)
        if named:
            bc["extra"] += "\n\nCONVERSATIONS NAMED WITH @ IN THIS QUESTION: " + ", ".join(f"“{store.conversation(i)['title']}” (id {i})" for i in named)
        keys = [k for k in dict.fromkeys(str(k) for k in body.mentions) if re.fullmatch(r"[A-Z0-9]{8}", k)][:20]
        # Items added with @ stay in this conversation's scope for its later questions too (0.44.43: one question only).
        # Each question's own are kept with it (its message's "mentions"), so they come back after a restart.
        earlier = [str(k) for r in asked for k in (r.get("mentions") or [])]
        added = [k for k in dict.fromkeys(keys + earlier) if re.fullmatch(r"[A-Z0-9]{8}", k)][:40]
        if added:   # @: these items join the scope, whatever the context; the context itself is unchanged
            try:
                meta = await asyncio.to_thread(library.items_meta, keys)
            except Exception:
                meta = {}
            m = bc["ws"]["manifest"]
            m["items"] = {**m.get("items", {}), **{k: {**meta.get(k, {"title": "", "authors": "", "year": ""}), "tags": [], "via": "mention"} for k in added}}
            bc["ws"]["exclude"] = [k for k in bc["ws"].get("exclude", []) if k not in added]
            bc["no_library"] = bc["notes_only"] = False
            line = lambda k: f"- {meta.get(k, {}).get('authors', '')} {meta.get(k, {}).get('year', '')}, “{meta.get(k, {}).get('title', '')}” [{k}]"
            now = [k for k in added if k in keys]; before = [k for k in added if k not in keys]
            parts = (["NAMED WITH @ IN THIS QUESTION:\n" + "\n".join(map(line, now))] if now else []) + \
                    (["ADDED WITH @ EARLIER IN THIS CONVERSATION:\n" + "\n".join(map(line, before))] if before else [])
            bc["extra"] = "\n\n".join(x for x in (bc["extra"], "ITEMS THE RESEARCHER ADDED TO THIS CONVERSATION (in scope even if outside "
                                                   "the scope; read them, by key, where the question bears on them).\n" + "\n".join(parts)) if x)
        if skill:
            bc["extra"] = "\n\n".join(x for x in (bc["extra"], f"THE RESEARCHER INVOKED THE SKILL “{skill['name']}” FOR THIS "
                                                   f"QUESTION (follow it unless it conflicts with the rules above):\n{skill['body']}") if x)
            q_saved = f"/{skill_slug(skill['name'])} {q}"
        else:
            q_saved = q
        ctx_s = round(time.time() - t_ctx, 1)   # gathering the context (memory, notes, files, project) before Claude
        history = store.messages(cid)
        if body.retry and history and history[-1]["role"] == "user" and history[-1]["content"].strip() in (q, q_saved):
            last, history = history[-1], history[:-1]   # asked already, unanswered: answered now
            act = journal.waiting(cid, last["id"]) or undo.Act("Answer")
        else:
            # What was added and removed since the last question, and what changed by itself: a line above this one.
            since = {}
            try:
                if last_asked(cid):
                    ops = next((a["ops"] for a in full if a["type"] == "changes"), [])
                    new = await asyncio.to_thread(lambda: scope_news(scope_of(ctx)[2], cid))
                    since = {**({"ops": ops} if ops else {}), **({"news": new} if new else {})}
            except LibraryError:
                pass
            act = undo.Act("Question")
            with journal.within(act):
                store.add_message(cid, "user", q_saved, {**controls, "context": ctx, **({"mentions": keys} if keys else {}),
                                                       **({"conversations": named} if named else {}), **since})
                if ctx != full:
                    store.update_conversation(cid, context=ctx)     # its changes went with the question
            journal.push(act)
        act.open = act.waiting = True     # the answer is part of it
        log("ask.start", conversation=cid, context=[a["type"] for a in ctx], scope=bc["scope"], extra_chars=len(bc["extra"]), mentions=keys, added=added,
            no_library=bc["no_library"])

        async def stream():
            try:
                async for x in answer():
                    yield x
            finally:
                act.open = act.waiting = False
                if not act.dropped and act not in journal.done and act not in journal.undone:
                    journal.push(act)       # a question from before, answered only now

        async def answer():
            t0 = time.time()
            yield _sse({"type": "conversation", "id": cid})
            if changed or once:
                # controls: the conversation's (saved) settings; answer: this answer's, with the one-off changes in "once".
                yield _sse({"type": "controls", "controls": saved_controls, "changed": changed, "once": once, "answer": controls, "default": False})
            saved = False
            try:
                async for ev in run_turn(settings, library, bc["ws"], history, q, controls["depth"], controls["language"],
                                         bc["scope"], controls["length"], bc["brief"], voice, bc["notes"], bc["notes_only"],
                                         bc["extra"], bc["readers"], bc["no_library"],
                                         model=controls["model"], effort=controls["effort"]):
                    if ev["type"] == "done":
                        usage_cache["t"] = min(usage_cache["t"], time.time() - 480)   # an answer: due again in 2 minutes
                        tm = ev["run"].setdefault("timing", {})
                        # Hoopoe's own preparing (the context, the history, the sources) before Claude starts: part of
                        # the wait, so of the answer's time too (0.44.35)
                        tm["prepare_s"] = round(ctx_s, 1)
                        ev["run"]["duration_s"] = round((ev["run"].get("duration_s") or 0) + ctx_s, 1)
                        names = {"search_library": "searches", "search_exact": "exact searches", "find_in_item": "finds",
                                 "read_pages": "page reads", "search_notes": "note searches", "read_note": "note reads",
                                 "search_sites": "site searches", "read_conversation": "conversation reads",
                                 "read_file": "file reads", "search_folder": "folder searches", "read_folder_file": "folder reads",
                                 "search_my_works": "voice searches", "item_metadata": "records", "list_scope": "scope lists"}
                        parts = [f"context {ctx_s} s", f"Claude Code starting {tm.get('start_s', 0)} s",
                                 f"Claude {tm.get('claude_s', 0)} s over {ev['run'].get('num_turns') or '?'} turns "
                                 f"(first reply after {tm.get('first_s', 0)} s)"]
                        parts += [f"{names.get(k, k)} {v[1]} s ×{v[0]}" for k, v in sorted((tm.get("tools") or {}).items(), key=lambda kv: -kv[1][1])
                                  if k != "propose_memory"]
                        log("ask.done", f"Answered in {round(time.time() - t0)} s ({ev['run'].get('searches', 0)} searches, "
                            f"{len(ev['run'].get('sources', []))} sources)" + ("" if ev["answer"] else ": no answer"),
                            "info" if ev["answer"] else "warn", conversation=cid, s=round(time.time() - t0, 1),
                            chars=len(ev["answer"] or ""), searches=ev["run"].get("searches"), stop=ev["run"].get("stop"),
                            context_s=ctx_s, timing=tm, took=", ".join(parts), model=controls["model"], effort=controls["effort"], depth=controls.get("depth"))
                        if act.dropped:
                            return      # undone meanwhile
                        if ev["answer"]:
                            with journal.within(act):
                                mid = store.add_message(cid, "assistant", ev["answer"], ev["run"])["id"]
                                ev["message_id"] = mid
                                saved = True
                                entries = [store.add_memory(bc["memory_home"], pr["provenance"], pr["text"], kind=pr["kind"],
                                                            state="approved" if pr["researcher_asked"] else "proposed",
                                                            evidence=pr["evidence"], origin={"conversation_id": cid, "message_id": mid})
                                           for pr in ev["run"].get("memory_proposals", [])]
                                if entries:
                                    ev["memory"] = entries
                    else:
                        log("ask.event", type=ev["type"], step=ev.get("kind"), text=(ev.get("text") or "")[:200])
                        if ev.get("kind") == "auth":
                            mine = bool(claude_auth.token())
                            log("claude.auth", f"The AI model refused the sign-in ({'Hoopoe’s own token' if mine else 'Claude Code’s sign-in'}): "
                                f"{ev.get('detail') or ''}", "warn")
                            if mine:   # Hoopoe's token doesn't work: drop it, so signing in again makes a new one
                                await asyncio.to_thread(claude_auth.forget)
                                settings.save(claude_token_at=0)
                            ev["source"] = "hoopoe" if mine else "claude-code"
                    yield _sse(ev)
            except Exception as e:
                log("ask.exception", f"The question failed: {type(e).__name__}: {e}", "error", trace=traceback.format_exc()[-2000:])
                yield _sse({"type": "error", "text": f"{type(e).__name__}: {e}"})
            if not saved:
                yield _sse({"type": "status", "text": "No answer was saved for this question."})
                return
            try:   # Abstract and Structure, rewritten with each answer (the ribbon's title unfolds them)
                summ = await make_summary(settings, store.messages(cid))
                if summ and not act.dropped:
                    with journal.within(act):
                        store.update_conversation(cid, summary=summ)
                    yield _sse({"type": "summary", "id": cid, "summary": summ})
            except Exception as e:
                log("summary.error", f"Couldn't summarize the conversation: {e}", "warn")
            try:
                if ((store.conversation(cid) or {}).get("controls") or {}).get("named"):
                    return   # named by the researcher: kept
                title = await make_title(settings, store.messages(cid))
                c2 = store.conversation(cid)
                if title and c2 and title != c2["title"] and act.open:
                    with journal.within(act):
                        store.update_conversation(cid, title=title)
                    yield _sse({"type": "title", "id": cid, "text": title})
            except Exception as e:
                log("title.error", f"Couldn't update the conversation's topic: {e}", "warn")

        return StreamingResponse(stream(), media_type="text/event-stream",
                                 headers={"Cache-Control": "no-cache", "X-Accel-Buffering": "no"})

    @app.get("/api/conversations/{cid}/summary")
    async def conv_summary(cid: str):
        c = store.conversation(cid)
        if not c:
            raise HTTPException(404, "No such conversation")
        return {"summary": c.get("summary")}

    @app.post("/api/conversations/{cid}/summary")
    async def conv_summarize(cid: str):
        """↻: write the summary again now."""
        if not store.conversation(cid):
            raise HTTPException(404, "No such conversation")
        summ = await make_summary(settings, store.messages(cid))
        if summ:
            store.update_conversation(cid, summary=summ)
        return {"summary": summ}

    # ---------- prompts (skill.md-style instructions) ----------

    @app.get("/api/prompts")
    async def prompts():
        store.ingest()
        return store.prompts()

    @app.post("/api/prompts")
    async def prompt_new(body: PromptIn):
        if not body.name.strip():
            raise HTTPException(400, "Give the prompt a name.")
        pr = store.save_prompt(None, name=body.name.strip(), body=body.body)
        log("prompt.new", f"Prompt “{pr['name']}” created")
        return pr

    @app.put("/api/prompts/{pid}")
    async def prompt_save(pid: str, body: PromptIn):
        store.prompt(pid) or _404()
        return store.save_prompt(pid, name=body.name.strip(), body=body.body)

    @app.delete("/api/prompts/{pid}")
    async def prompt_del(pid: str):
        store.prompt(pid) or _404()
        store.delete_prompt(pid)
        return {"ok": True}

    # ---------- attached files ----------

    @app.post("/api/files")
    async def file_add(body: FileIn):
        text = body.text
        if body.base64:
            import base64
            raw = base64.b64decode(body.base64)
            if body.name.lower().endswith(".pdf"):
                try:
                    import pypdfium2 as pdfium
                    doc = pdfium.PdfDocument(raw)
                    text = "\n\n".join(f"[p. {i + 1}]\n" + doc[i].get_textpage().get_text_range() for i in range(len(doc)))
                except Exception as e:
                    raise HTTPException(400, f"Couldn't read that PDF: {e}")
            else:
                text = raw.decode("utf-8", errors="replace")
        if not text.strip():
            raise HTTPException(400, "That file has no text Hoopoe can read.")
        att_dir.mkdir(parents=True, exist_ok=True)
        fid = time.strftime("%Y%m%d%H%M%S") + "-" + secrets.token_hex(3)
        (att_dir / f"{fid}.txt").write_text(text, encoding="utf-8")
        (att_dir / f"{fid}.json").write_text(json.dumps({"name": body.name, "chars": len(text)}), encoding="utf-8")
        log("file.add", f"Attached file “{body.name}” ({len(text):,} characters)", file=fid)
        return {"type": "file", "id": fid, "name": body.name, "chars": len(text)}

    # ---------- the vault, chosen among the ones Obsidian knows ----------

    @app.get("/api/vaults")
    async def vaults_list():
        chosen = settings.get("vaults")
        if chosen is None:   # before several vaults could be indexed: the one chosen, if its notes were indexed
            conf = paths.index_conf_dir() / "index.conf"
            on = conf.exists() and (await asyncio.to_thread(_read_shell_conf, conf, ["NOTES_ENABLED"])).get("NOTES_ENABLED") == "yes"
            chosen = [settings.get("vault_name")] if on and settings.get("vault_name") else []
        base = {"cli": bool(vault.cli()), "chosen": chosen, "selected": settings.get("vault_name") or ""}
        if not base["cli"]:
            return {**base, "vaults": []}
        try:
            names = await asyncio.to_thread(vault.vaults)
        except vault.VaultError as e:
            msg = str(e)
            if re.search(r"unable to find obsidian|not running|ECONNREFUSED", msg, re.I):
                return {**base, "vaults": [], "running": False, "error": "Obsidian isn't running. Open it to choose the vaults to read."}
            return {**base, "vaults": [], "error": msg}
        return {**base, "vaults": names, "running": True}

    @app.post("/api/vaults/select")
    async def vaults_select(body: dict):
        """The vaults whose notes are indexed (none: notes aren't). The first is also the one Hoopoe reads and searches
        by words through Obsidian. (An older page sends {"name"}: one vault.)"""
        names = body.get("names")
        if names is None:
            names = [str(body.get("name", "")).strip()] if str(body.get("name", "")).strip() else []
        names = [str(n).strip() for n in names if str(n).strip()]
        folders = []
        for n in names:
            where = await asyncio.to_thread(vault.path, n)
            if not where:
                raise HTTPException(400, f"Obsidian didn't say where the vault “{n}” is. Is Obsidian running?")
            if "|" in where:
                raise HTTPException(400, f"The vault “{n}” is in a folder whose name has a “|”, which the Corpus can't take.")
            folders.append(where)
        settings.save(vaults=names, vault_name=names[0] if names else "")
        try:
            if folders:
                await set_index_setting(IndexSetting(key="VAULT_DIR", value="|".join(folders)))
            await set_index_setting(IndexSetting(key="NOTES_ENABLED", value="yes" if folders else "no"))
        except HTTPException as e:
            log("vault.select", f"Couldn't point the Corpus at the vaults: {e.detail}", level="warn")
            raise
        log("vault.select", f"Notebooks indexed from: {', '.join(names) or 'no notebook'}")
        return {"ok": True, "chosen": names, "paths": folders}   # (was `paths`, the module: every save failed with a 500)

    # ---------- memory ----------

    @app.get("/api/contexts/{wid}/memory")
    async def context_memory(wid: str):
        """A context's memory, as its page lists it. (A conversation's is /api/conversations/{cid}/memory.)"""
        store.workspace(wid) or _404()
        return store.memories(wid)

    @app.patch("/api/memory/{mid}")
    async def memory_update(mid: str, body: MemoryUpdate):
        store.memory(mid) or _404()
        fields = {k: v for k, v in body.model_dump().items() if v is not None}
        if "state" in fields and fields["state"] not in ("proposed", "approved", "archived"):
            raise HTTPException(400, "Unknown state.")
        if "provenance" in fields and fields["provenance"] not in PROVENANCES:
            raise HTTPException(400, "Unknown kind.")
        if "text" in fields:
            fields["text"] = " ".join(fields["text"].split())
        if fields.get("flagged") is False:
            fields["flag_reason"] = ""
        store.update_memory(mid, **fields)
        return store.memory(mid)

    @app.delete("/api/memory/{mid}")
    async def memory_delete(mid: str):
        store.memory(mid) or _404()
        store.delete_memory(mid)
        return {"ok": True}

    # ---------- voices ----------

    def voice_out(v: dict) -> dict:
        m = v.get("manifest", {})
        return {**{k: val for k, val in v.items() if k != "manifest"}, "n_works": len(m),
                "works": [{"key": k, **x} for k, x in m.items()],
                "excluded_works": [{"key": k, **x} for k, x in v.get("excluded", {}).items()]}

    def resolve_voice(data: dict) -> tuple[dict, dict]:
        found = library.by_creator(data.get("authors", []))
        for k in data.get("include", []):
            if k not in found:
                found[k] = {**library.items_meta([k]).get(k, {"title": "(not found)", "authors": "", "year": ""}),
                            "added": True}
        excluded = {k: found.pop(k) for k in list(found) if k in set(data.get("exclude", []))}
        return found, excluded

    @app.get("/api/voices")
    async def voices():
        store.ingest()
        return [{k: v for k, v in voice_out(x).items() if k not in ("works", "excluded_works", "profile")}
                for x in store.voices()]

    @app.get("/api/voices/{vid}")
    async def voice_get(vid: str):
        v = store.voice(vid) or _404()
        return voice_out(v)

    @app.post("/api/voices/preview")
    async def voice_preview(body: VoiceIn):
        try:
            found, excluded = await asyncio.to_thread(resolve_voice, {"authors": body.authors or [],
                                                                      "include": body.include or [], "exclude": body.exclude or []})
        except LibraryError as e:
            raise HTTPException(502, str(e))
        return {"n_works": len(found), "works": [{"key": k, **x} for k, x in found.items()],
                "excluded": [{"key": k, **x} for k, x in excluded.items()]}

    @app.get("/api/creators")
    async def creators(q: str = ""):
        if len(q.strip()) < 2:
            return []
        try:
            return await asyncio.to_thread(library.creators, q.strip())
        except LibraryError as e:
            raise HTTPException(502, str(e))

    @app.post("/api/voices")
    async def voice_create(body: VoiceIn):
        if not (body.name or "").strip() or not (body.authors or body.include):
            raise HTTPException(400, "A voice needs a name and at least one author (or work).")
        slug = slugify(body.slug or body.name)
        if store.voice(slug):
            raise HTTPException(400, f"There's already a voice “{slug}”.")
        data = {"name": body.name.strip(), "slug": slug, "authors": body.authors or [], "include": body.include or [],
                "exclude": body.exclude or [], "profile": body.profile or "", "notes": body.notes or ""}
        try:
            data["manifest"], data["excluded"] = await asyncio.to_thread(resolve_voice, data)
        except LibraryError as e:
            raise HTTPException(502, str(e))
        return voice_out(store.create_voice(**data))

    @app.patch("/api/voices/{vid}")
    async def voice_update(vid: str, body: VoiceIn):
        v = store.voice(vid) or _404()
        fields = {k: val for k, val in body.model_dump().items() if val is not None}
        if "slug" in fields:
            fields["slug"] = slugify(fields["slug"])
            other = store.voice(fields["slug"])
            if other and other["id"] != v["id"]:
                raise HTTPException(400, f"There's already a voice “{fields['slug']}”.")
        if {"authors", "include", "exclude"} & set(fields):
            try:
                fields["manifest"], fields["excluded"] = await asyncio.to_thread(resolve_voice, {**v, **fields})
            except LibraryError as e:
                raise HTTPException(502, str(e))
        store.update_voice(v["id"], **fields)
        return voice_out(store.voice(v["id"]))

    @app.delete("/api/voices/{vid}")
    async def voice_delete(vid: str):
        v = store.voice(vid) or _404()
        store.delete_voice(v["id"])
        return {"ok": True}

    @app.post("/api/voices/{vid}/draft")
    async def voice_draft(vid: str, body: DraftRequest | None = None):
        v = store.voice(vid) or _404()
        if not v.get("manifest"):
            raise HTTPException(400, "This voice has no works yet.")
        log("voice.draft", f"Drafting the profile of {v['name']} from {len(v['manifest'])} works", voice=v["id"], works=len(v["manifest"]))
        try:
            # Round after round while works are left unread (each round goes on from the last), up to five.
            text, exhausted, used = await draft_profile(settings, library, v, previous=(body.previous if body else ""))
            rounds = 1
            while exhausted and text and rounds < 5:
                more, exhausted, n = await draft_profile(settings, library, v, previous=text)
                text, used, rounds = (more or text), used + n, rounds + 1
        except Exception as e:
            raise HTTPException(500, f"Drafting failed: {type(e).__name__}: {e}")
        if not text:
            raise HTTPException(500, "The engine returned no profile.")
        return {"profile": text, "exhausted": exhausted, "searches": used}

    # ---------- appearance ----------

    @app.get("/api/appearance")
    async def appearance():
        return {"accent": settings["accent"], "font": settings.get("font") or "system", "theme": settings.get("theme") or "system", "font_size": settings.get("font_size") or "medium", "icon_style": settings.get("icon_style") if settings.get("icon_style") in ICON_STYLES else "tips", "palette": settings.get("palette") or "grey", "icon_color": settings.get("icon_color") or "#7a2a24", "response_font": _font_choice(settings.get("response_font"), ANSWER_FONTS, "newyork"), "question_font": _font_choice(settings.get("question_font"), QUESTION_FONTS, "newyork"), "eli_font": _font_choice(settings.get("eli_font"), ELI_FONTS, "helvetica"), "cite_color": settings.get("cite_color") or "accent", "cite_style": "text" if settings.get("cite_style") == "text" else "sidenotes", "usage_from": int(75 if settings.get("usage_from") is None else settings.get("usage_from")), "line_spacing": settings.get("line_spacing") or "airy", "margins": settings.get("margins") or "medium", "voice_searches": int(settings.get("voice_searches") or 40), "show_options": bool(settings.get("show_options")), "notice_position": settings.get("notice_position") or "top-right", }

    @app.post("/api/appearance")
    async def set_appearance(body: Appearance):
        if body.accent is not None:
            if not re.fullmatch(r"#[0-9a-fA-F]{6}", body.accent):
                raise HTTPException(400, "Use a color like #2f6fed.")
            settings.save(accent=body.accent.lower())
        if body.theme is not None:
            if body.theme not in ("light", "dark", "system"):
                raise HTTPException(400, "The color mode is light, dark or system.")
            settings.save(theme=body.theme)
        if body.font is not None:
            if body.font not in ("system", "serif", "rounded", "mono"):
                raise HTTPException(400, "The interface font is system, serif, rounded or mono.")
            settings.save(font=body.font)
        if body.font_size is not None:
            if body.font_size not in ("small", "medium", "large"):
                raise HTTPException(400, "The text size is small, medium or large.")
            settings.save(font_size=body.font_size)
        if body.cite_color is not None:
            if body.cite_color != "accent" and not re.fullmatch(r"#[0-9a-fA-F]{6}", body.cite_color):
                raise HTTPException(400, "Use a color like #2f6fed, or accent.")
            settings.save(cite_color=body.cite_color.lower())
        if body.response_font is not None:
            if body.response_font not in ANSWER_FONTS:
                raise HTTPException(400, "The answer font is one of: " + ", ".join(ANSWER_FONTS) + ".")
            settings.save(response_font=body.response_font)
        if body.question_font is not None:
            if body.question_font not in QUESTION_FONTS:
                raise HTTPException(400, "The question font is one of: " + ", ".join(QUESTION_FONTS) + ".")
            settings.save(question_font=body.question_font)
        if body.eli_font is not None:
            if body.eli_font not in ELI_FONTS:
                raise HTTPException(400, "The comments' font is one of: " + ", ".join(ELI_FONTS) + ".")
            settings.save(eli_font=body.eli_font)
        if body.margins is not None:
            if body.margins not in ("wide", "medium", "narrow"):
                raise HTTPException(400, "Margins are wide, medium or narrow.")
            settings.save(margins=body.margins)
        if body.line_spacing is not None:
            if body.line_spacing not in ("compact", "medium", "airy"):
                raise HTTPException(400, "Line spacing is compact, medium or airy.")
            settings.save(line_spacing=body.line_spacing)
        if body.icon_style is not None:
            if body.icon_style not in ICON_STYLES:
                raise HTTPException(400, "The app icon is ink, tips, wash, seal or dark.")
            settings.save(icon_style=body.icon_style)
        if body.palette is not None:
            if body.palette not in ("grey", "patina", "sand"):
                raise HTTPException(400, "The theme is grey, patina or sand.")
            settings.save(palette=body.palette)
        if body.usage_from is not None:
            if not 0 <= body.usage_from <= 101:
                raise HTTPException(400, "Usage shows from a share between 0 and 100 (101: never).")
            settings.save(usage_from=body.usage_from)
        if body.cite_style is not None:
            if body.cite_style not in ("sidenotes", "text"):
                raise HTTPException(400, "Citations are sidenotes or text.")
            settings.save(cite_style=body.cite_style)
        if body.icon_color is not None:
            if body.icon_color != "accent" and not re.fullmatch(r"#[0-9a-fA-F]{6}", body.icon_color):
                raise HTTPException(400, "Use a color like #7a2a24, or accent.")
            settings.save(icon_color=body.icon_color.lower())
        if body.voice_searches is not None:
            if not 5 <= body.voice_searches <= 500:
                raise HTTPException(400, "Library searches per round: between 5 and 500.")
            settings.save(voice_searches=body.voice_searches)
        if body.show_options is not None:
            settings.save(show_options=body.show_options)
        if body.notice_position is not None:
            if body.notice_position not in ("top-right", "top-left", "bottom-right", "bottom-left"):
                raise HTTPException(400, "Notifications: top-right, top-left, bottom-right or bottom-left.")
            settings.save(notice_position=body.notice_position)
        return {"ok": True}

    # ---------- snapshot and maintenance ----------

    @app.get("/api/maintenance")
    async def maintenance_state():
        return await asyncio.to_thread(maint.state)

    @app.get("/api/zotero/bridge")
    async def bridge_get():
        tok, where = zotero_tags.token(settings)
        return {"set": bool(tok), "from": where}

    @app.post("/api/zotero/bridge")
    async def bridge_set(body: dict):
        """Save the Debug Bridge token (empty: forget it), then check it against Zotero."""
        settings.save(zotero_bridge_token=str(body.get("token", "")).strip())
        tok, where = zotero_tags.token(settings)
        if not tok:
            return {"set": False, "from": ""}
        try:
            ok = await asyncio.to_thread(zotero_tags.run, "return JSON.stringify({ok: 1+1})", tok, 10)
            return {"set": True, "from": where, "works": isinstance(ok, dict) and ok.get("ok") == 2}
        except zotero_tags.BridgeError as e:
            return {"set": True, "from": where, "works": False, "error": str(e)}


    @app.get("/api/index/failed")
    async def index_failed():
        return {"count": await asyncio.to_thread(maint.failed_count)}

    @app.get("/api/maintenance/job")
    async def maintenance_job():
        return {"job": maint.job_only()}

    @app.post("/api/maintenance/update")
    async def maintenance_update(body: dict | None = None):
        """Update. With a stopped update: Repeat ({"scheduled": true}) continues an interrupted or failed one and
        leaves a paused one alone (you paused it); start_over runs a new one in its place."""
        body = body or {}
        rec = maint.unfinished()
        try:
            if rec and body.get("scheduled"):
                if rec.get("state") == "paused":
                    return {"skipped": "paused"}
                return maint.resume(refresh_all)
            return maint.start_update(refresh_all, retry_failed=bool(body.get("retry_failed")))
        except RuntimeError as e:
            raise HTTPException(409, str(e))

    @app.post("/api/maintenance/pause")
    async def maintenance_pause():
        return {"ok": await asyncio.to_thread(maint.pause)}

    @app.post("/api/maintenance/resume")
    async def maintenance_resume():
        try:
            return maint.resume(refresh_all)
        except RuntimeError as e:
            raise HTTPException(409, str(e))

    @app.post("/api/maintenance/cancel")
    async def maintenance_cancel():
        return {"ok": await asyncio.to_thread(maint.cancel)}

    @app.post("/api/debug-report")
    async def debug_report_save():
        """Help → Save Debug Report…: the zip on the Desktop (see debug_report); its path, for the app to show it."""
        from . import debug_report
        try:
            st = await needs(fresh=True)
        except Exception as e:
            st = {"error": str(e)}
        out = await asyncio.to_thread(debug_report.build, Path.home() / "Desktop", st, maint.history(10), maint.log_text)
        return {"path": str(out)}

    @app.get("/api/maintenance/log/{run_id}")
    async def maintenance_log(run_id: str):
        if not re.fullmatch(r"[\w-]+", run_id):
            _404()
        return PlainTextResponse(maint.log_text(run_id))

    @app.post("/api/pick")
    async def pick_path(body: PickIn):
        if body.kind not in ("folder", "file", "vault"):
            raise HTTPException(400, "kind is folder, file or vault")
        if platform.system() != "Darwin":
            raise HTTPException(501, "The Finder chooser works on macOS only; type the path instead.")
        try:
            return {"path": await asyncio.to_thread(pick, body.kind)}
        except Exception as e:
            raise HTTPException(500, str(e))

    @app.get("/api/index/jobs")
    async def index_jobs():
        return await asyncio.to_thread(library.running_jobs, maint.own_pids())

    @app.post("/api/index/jobs/stop")
    async def index_job_stop(body: dict):
        try:
            pid = int(body.get("pid", 0))
        except (TypeError, ValueError):
            pid = 0
        if pid not in {j["pid"] for j in await asyncio.to_thread(library.running_jobs)}:
            raise HTTPException(400, "That process isn't an update or OCR.")
        try:
            os.kill(pid, signal.SIGTERM)
        except OSError as e:
            raise HTTPException(400, f"Couldn't stop it: {e}")
        log("index.stop", f"Stopped process {pid} (an update or OCR)")
        return {"ok": True}

    @app.post("/api/snapshot/export")
    async def snapshot_export(body: PathIn):
        if not Path(body.path).expanduser().is_dir():
            raise HTTPException(400, "Choose an existing folder.")
        try:
            return maint.start_export(str(Path(body.path).expanduser()))
        except RuntimeError as e:
            raise HTTPException(409, str(e))

    @app.post("/api/snapshot/inspect")
    async def snapshot_inspect(body: PathIn):
        if not Path(body.path).expanduser().is_file():
            raise HTTPException(400, "Choose a snapshot file (.hoopoesnap).")
        return await asyncio.to_thread(maint.inspect, str(Path(body.path).expanduser()))

    @app.post("/api/snapshot/import")
    async def snapshot_import(body: PathIn):
        if not Path(body.path).expanduser().is_file():
            raise HTTPException(400, "Choose a snapshot file (.hoopoesnap).")
        try:
            return maint.start_import(str(Path(body.path).expanduser()), body.force)
        except RuntimeError as e:
            raise HTTPException(409, str(e))

    # ---------- activity (the running log) ----------

    @app.post("/api/activity")
    async def activity_add(body: Activity):
        log("ui." + re.sub(r"[^\w.-]", "", body.kind)[:30], body.text[:500],
            body.level if body.level in ("info", "warn", "error") else "info")
        return {"ok": True}

    @app.get("/api/activity")
    async def activity(limit: int = 400, technical: bool = False):
        out = []
        for f in sorted(log_dir.glob("activity-*.jsonl"), reverse=True):
            for line in reversed(f.read_text(encoding="utf-8", errors="replace").splitlines()):
                try:
                    e = json.loads(line)
                except json.JSONDecodeError:
                    continue
                if technical or e.get("msg"):
                    out.append(e)
                if len(out) >= min(limit, 3000):
                    return {"events": out, "folder": str(log_dir)}
        return {"events": out, "folder": str(log_dir)}

    # ---------- updates (Settings → Updates) ----------
    def update_prefs() -> dict:
        mode = settings.get("update_mode") or "ask"
        return {"mode": mode if mode in updates.MODES else "ask", "check_daily": True}   # always (0.44.50: no Updates pane)

    @app.get("/api/update")
    async def update_check(app_version: str = Query("", alias="app"), force: bool = False):
        r = await asyncio.to_thread(updates.check, app_version, force)
        if force and r.get("error"):
            log("update.check", r["error"], "warn")
        elif force:
            log("update.check", latest=r.get("latest"), current=r["current"])   # technical: no message
        return {**r, **update_prefs()}

    @app.post("/api/update/settings")
    async def update_settings(body: dict):
        changes = {}
        if "mode" in body:
            if body["mode"] not in updates.MODES:
                raise HTTPException(400, f"Unknown update mode: {body['mode']}")
            changes["update_mode"] = body["mode"]
        if "check_daily" in body:
            changes["update_check"] = bool(body["check_daily"])
        if changes:
            settings.save(**changes)
        return update_prefs()

    @app.post("/api/update/download")
    async def update_download(body: dict):
        v = str(body.get("version") or "")
        if not re.fullmatch(r"\d+(\.\d+){1,3}", v):
            raise HTTPException(400, "Which version?")
        try:
            p = await asyncio.to_thread(updates.download, v)
        except (updates.UpdateError, subprocess.TimeoutExpired) as e:
            msg = str(e) if isinstance(e, updates.UpdateError) else "The download took too long."
            log("update.download", msg, "error")
            raise HTTPException(502, msg)
        log("update.download", f"Downloaded Hoopoe {v}", version=v)
        return {"downloaded": True, "path": str(p)}

    @app.post("/api/update/install")
    async def update_install(body: dict):
        if platform.system() != "Darwin":
            raise HTTPException(400, "Updates install on a Mac only.")
        v = str(body.get("version") or "") or None
        updates.install(v, log_dir, reopen=body.get("reopen", True) is not False, background=bool(body.get("background")))
        log("update.install", f"Updating to Hoopoe {v or 'the newest version'}: Hoopoe restarts by itself", version=v)
        return {"started": True}

    # ---------- preferences the Mac app keeps (hotkeys, pinned projects), synced like the rest ----------
    @app.get("/api/prefs")
    async def prefs_get():
        return {k: settings.get(k) for k in APP_PREFS}

    @app.post("/api/prefs")
    async def prefs_set(body: dict):
        changes = {k: v for k, v in body.items() if k in APP_PREFS}
        if changes:
            settings.save(**changes)
        return {"saved": sorted(changes)}

    # ---------- feedback ----------

    fb_dir = Path(settings["sync_dir"]) / "feedback"

    @app.post("/api/feedback")
    async def feedback(body: Feedback):
        if not body.text.strip():
            raise HTTPException(400, "Describe what happened.")
        fb_dir.mkdir(parents=True, exist_ok=True)
        fid = time.strftime("%Y%m%d-%H%M%S") + "_" + DEVICE
        st = await status()
        job = maint.job
        report = {"id": fid, "time": time.strftime("%Y-%m-%d %H:%M:%S %z"), "device": DEVICE,
                  "app_version": __version__, "platform": platform.platform(), "text": body.text.strip(),
                  "view": body.view, "status": st,
                  "maintenance": {k: v for k, v in job.items() if k != "lines"} | {"tail": list(job["lines"])[-40:]}
                  if job else None,
                  "server_log": list(events)[-600:], "client_log": body.client_log[-600:]}
        (fb_dir / f"{fid}.json").write_text(json.dumps(report, ensure_ascii=False, indent=1, default=str),
                                            encoding="utf-8")
        errors = [e for e in report["server_log"] if "exception" in e["kind"] or "error" in e["kind"]][-5:]
        cerr = [e for e in body.client_log if isinstance(e, dict) and e.get("level") == "error"][-5:]
        slow = [e for e in report["server_log"] if e["kind"] == "http" and e.get("ms", 0) > 3000][-5:]
        md = [f"## {report['time']} · {DEVICE} · v{__version__}", "", body.text.strip(), "",
              f"- Screen: {body.view.get('screen', '?')}",
              f"- Engine: {st['engine']}; index update running: {st['update_running']}; Hoopoe's copy: {st['read_copy']}; "
              f"maintenance: {st['maintenance'] or 'none'}"]
        for label, rows in (("Server errors", errors), ("Client errors", cerr), ("Slow requests (>3 s)", slow)):
            if rows:
                md.append(f"- {label}:")
                md += [f"  - {json.dumps(r, ensure_ascii=False)[:300]}" for r in rows]
        md += [f"- Full logs: `{fid}.json`", "- Status: open", ""]
        (fb_dir / f"{fid}.md").write_text("\n".join(md), encoding="utf-8")
        log("feedback", f"Problem report saved ({fid})", id=fid)
        return {"id": fid, "folder": str(fb_dir)}

    @app.get("/api/feedback")
    async def feedback_list():
        if not fb_dir.exists():
            return []
        out = []
        for p in sorted(fb_dir.glob("*_*.md"), reverse=True):
            lines = p.read_text(encoding="utf-8").splitlines()
            out.append({"id": p.stem, "heading": lines[0].lstrip("# ") if lines else "",
                        "text": "\n".join(lines[2:4]).strip()[:300], "logs": p.with_suffix(".json").exists()})
        return out

    @app.post("/api/feedback/export")
    async def feedback_export(body: FeedbackPick):
        """The chosen reports as one document plus a zip of the document and their logs, ready to send."""
        import zipfile
        ids = [i for i in body.ids if re.fullmatch(r"[\w-]+", i)]
        mds = [fb_dir / f"{i}.md" for i in sorted(ids, reverse=True) if (fb_dir / f"{i}.md").exists()]
        if not mds:
            raise HTTPException(400, "Choose at least one report.")
        out = fb_dir / "exports"
        out.mkdir(exist_ok=True)
        stem = "Hoopoe-feedback-" + time.strftime("%Y%m%d-%H%M")
        doc = out / f"{stem}.md"
        doc.write_text(f"# Hoopoe feedback ({len(mds)} report{'s' if len(mds) > 1 else ''})\n\nNewest first. Each report's full "
                       "logs are in the .json file with the same name.\n\n"
                       + "\n\n".join(m.read_text(encoding="utf-8") for m in mds), encoding="utf-8")
        z = out / f"{stem}.zip"
        with zipfile.ZipFile(z, "w", zipfile.ZIP_DEFLATED) as zf:
            zf.write(doc, doc.name)
            if body.logs:
                for m in mds:
                    j = m.with_suffix(".json")
                    if j.exists():
                        zf.write(j, j.name)
        log("feedback.export", f"Exported {count(len(mds), 'report')} to {z.name}", reports=len(mds))
        if platform.system() == "Darwin":
            subprocess.run(["open", "-R", str(z)])
        return {"zip": str(z), "doc": str(doc), "entries": len(mds)}

    @app.post("/api/feedback/delete")
    async def feedback_delete(body: FeedbackPick):
        n = 0
        for i in body.ids:
            if re.fullmatch(r"[\w-]+", i):
                for ext in (".md", ".json"):
                    f = fb_dir / f"{i}{ext}"
                    if f.exists():
                        f.unlink()
                        n += ext == ".md"
        log("feedback.delete", f"Deleted {count(n, 'report')}")
        return {"deleted": n}

    # ---------- small preferences of the embedded pages ----------

    UI_KEYS = {"snapshot_dir": str}   # where Export… last wrote a snapshot

    @app.get("/api/ui")
    async def ui_prefs():
        return {k: settings.get(k) for k in UI_KEYS} | {"home": str(Path.home())}   # home: to show paths with ~

    @app.post("/api/ui")
    async def ui_set(body: dict):
        key, value = body.get("key"), body.get("value")
        if key not in UI_KEYS or not isinstance(value, UI_KEYS[key]):
            raise HTTPException(400, "Unknown preference.")
        settings.save(**{key: value})
        return {"ok": True}

    # ---------- index settings (index.conf is the source of truth; see indexer.conf) ----------

    @app.get("/api/index/settings")
    async def index_settings():
        conf = paths.index_conf_dir() / "index.conf"
        values = await asyncio.to_thread(_read_shell_conf, conf, [k for k in INDEX_KEYS if k not in OWN_INDEX_KEYS]) if conf.exists() else {}
        values |= {"RERANK": "yes" if settings.get("rerank") else "no", "RERANK_MODEL": settings.get("rerank_model") or "",
                   "ZOTERO_TAGS": "yes" if settings.get("zotero_tags") else "no",
                   "FIX_EPUBS": "no" if settings.get("fix_epubs") is False else "yes",
                   "NOTEXT_TAG": settings.get("notext_tag") or "hoopoe_noattachment",
                   "MISREAD_TAGGING": "yes" if settings.get("misread_tagging") else "no",
                   "MISREAD_TAG": settings.get("misread_tag") or "hoopoe_misread",
                   "READ_TAGGING": "no" if settings.get("read_tagging") is False else "yes",
                   "READ_TAG": settings.get("read_tag") or "read"}
        return {"available": conf.exists(),
                "settings": [{"key": k, "label": lbl, "kind": kind, "options": opts, "needs_rebuild": rb,
                              "value": values.get(k) or INDEX_DEFAULTS.get(k, "")}
                             for k, (lbl, kind, opts, rb) in INDEX_KEYS.items()]}

    # ---------- Repeat: when the index updates itself ----------

    def _cli_path() -> str:
        here = Path(sys.executable).parent / "hoopoe"
        return str(here) if here.exists() else (shutil.which("hoopoe") or str(Path.home() / ".local/bin/hoopoe"))

    async def _repeat_rule() -> dict:
        return repeat.normalize(settings.get("repeat") or {"kind": "never"})

    async def _save_repeat(rule: dict):
        settings.save(repeat=rule)
        repeat.STATE.unlink(missing_ok=True)   # the next time is worked out again
        msg = await asyncio.to_thread(repeat.install, _cli_path(), rule["kind"] != "never")
        log("repeat.set", f"Update {repeat.describe(rule)}. {msg}".strip())

    def _last_update_end():
        from datetime import datetime
        for r in maint.history(200):   # newest first
            if r.get("kind") == "update" and r.get("finished"):
                return datetime.fromtimestamp(r["finished"])
        return None

    def _repeat_view(rule: dict) -> dict:
        from datetime import datetime
        nxt = repeat.upcoming(rule, datetime.now(), 4, _last_update_end())
        return {"rule": rule, "text": repeat.describe(rule), "next": [t.timestamp() for t in nxt]}

    @app.get("/api/index/repeat")
    async def repeat_get():
        return _repeat_view(await _repeat_rule())

    @app.post("/api/index/repeat")
    async def repeat_set(body: dict):
        try:
            rule = repeat.normalize(body.get("rule"))
        except repeat.RuleError as e:
            raise HTTPException(400, str(e))
        await _save_repeat(rule)
        return _repeat_view(rule)

    @app.post("/api/index/repeat/preview")
    async def repeat_preview(body: dict):
        try:
            return _repeat_view(repeat.normalize(body.get("rule")))
        except repeat.RuleError as e:
            return {"error": str(e)}

    @app.get("/api/index/models")
    async def index_models(kind: str):
        """The models to choose from, looked up now: Ollama's (embedding) or Hugging Face's (reranking)."""
        if kind == "embed":
            conf = paths.index_conf_dir() / "index.conf"
            cur = (await asyncio.to_thread(_read_shell_conf, conf, ["EMBED_MODEL"])).get("EMBED_MODEL", "") if conf.exists() else ""
            return await asyncio.to_thread(model_lists.embedding_models, cur or "bge-m3")
        if kind == "rerank":
            return await asyncio.to_thread(model_lists.reranking_models, settings.get("rerank_model") or RERANK_DEFAULT, RERANK_DEFAULT)
        raise HTTPException(400, "kind is embed or rerank.")

    @app.post("/api/index/settings")
    async def set_index_setting(body: IndexSetting):
        if body.key not in INDEX_KEYS:
            raise HTTPException(400, "Unknown setting.")
        if body.key in OWN_INDEX_KEYS:
            if body.key == "FIX_EPUBS":
                settings.save(fix_epubs=body.value == "yes")
                log("index.set", said(body.key, body.value), key=body.key)
                return {"ok": True, "output": "", "needs_rebuild": False}
            if body.key == "NOTEXT_TAG":
                tag = body.value.strip()
                if not tag or len(tag) > 100:
                    raise HTTPException(400, "The tag needs a name (at most 100 characters).")
                old = settings.get("notext_tag") or "hoopoe_noattachment"
                if tag != old:
                    # The items keep the old tag until the next tagging moves them to the new one.
                    settings.save(notext_tag=tag, notext_tag_prev=settings.get("notext_tag_prev") or old)
                    if settings.get("zotero_tags"):
                        threading.Thread(target=maint.tag_notext, daemon=True).start()
                log("index.set", said(body.key, tag), key=body.key)
                return {"ok": True, "output": "", "needs_rebuild": False}
            if body.key in ("MISREAD_TAGGING", "MISREAD_TAG"):   # 0.44.27
                v = body.value.strip()
                if body.key == "MISREAD_TAG":
                    if not v or len(v) > 100:
                        raise HTTPException(400, "The tag needs a name (at most 100 characters).")
                    old = settings.get("misread_tag") or "hoopoe_misread"
                    if v != old:   # the items keep the old tag until the next tagging moves them to the new one
                        settings.save(misread_tag=v, misread_tag_prev=settings.get("misread_tag_prev") or old)
                else:
                    settings.save(misread_tagging=v == "yes")
                if settings.get("misread_tagging") and (body.key == "MISREAD_TAGGING" or v != old):
                    threading.Thread(target=maint.tag_misread, daemon=True).start()   # now, not only at the next update
                log("index.set", said(body.key, v), key=body.key)
                return {"ok": True, "output": "", "needs_rebuild": False}
            if body.key in ("READ_TAGGING", "READ_TAG"):
                v = body.value.strip()
                if body.key == "READ_TAG" and (not v or len(v) > 100):
                    raise HTTPException(400, "The tag needs a name (at most 100 characters).")
                settings.save(**{OWN_INDEX_KEYS[body.key]: (v == "yes") if body.key == "READ_TAGGING" else v})
                if body.key == "READ_TAGGING" and v == "yes":   # tag now, not only at the next update
                    threading.Thread(target=maint.tag_read, daemon=True).start()
                log("index.set", said(body.key, v), key=body.key)
                return {"ok": True, "output": "", "needs_rebuild": False}
            if body.key == "ZOTERO_TAGS":
                settings.save(zotero_tags=body.value == "yes")
                if body.value == "yes":   # tag now, not only at the next update
                    threading.Thread(target=maint.tag_notext, daemon=True).start()
                log("index.set", said(body.key, body.value), key=body.key)
                return {"ok": True, "output": "", "needs_rebuild": False}
            if body.key == "RERANK_MODEL":
                name = body.value.strip()
                if name and not re.fullmatch(r"[\w.-]+/[\w.-]+", name):
                    raise HTTPException(400, "A reranking model is a Hugging Face name, like BAAI/bge-reranker-v2-m3.")
                settings.save(rerank_model=name or RERANK_DEFAULT)
            else:
                settings.save(rerank=body.value == "yes")
            rerank_errors.clear()
            if settings.get("rerank"):
                library.reranker.warm()   # the first time: downloads the model
            else:
                library.reranker.unload()
            log("index.set", said(body.key, body.value), key=body.key)
            return {"ok": True, "output": "", "needs_rebuild": False}
        from .indexer.conf import set_key
        ok, out = await asyncio.to_thread(set_key, body.key, body.value)
        log("index.set", said(body.key, body.value), key=body.key)
        if not ok:
            raise HTTPException(400, out.strip()[:500])
        return {"ok": True, "output": out.strip()[-1000:], "needs_rebuild": INDEX_KEYS[body.key][3]}

    return app


def _404():
    raise HTTPException(404, "Not found.")


def _sse(ev: dict) -> str:
    # ASCII only: the app reads the stream line by line, and Swift's lines also break at U+2028, U+2029 and U+0085,
    # which PDF text can carry; an answer quoting such a passage was cut in two, unreadable, and dropped (0.40.3).
    return f"data: {json.dumps(ev, ensure_ascii=True, default=str)}\n\n"


def _read_shell_conf(path: Path, keys: list[str]) -> dict:
    """index.conf's values (see indexconf)."""
    from . import indexconf
    return indexconf.read(keys, path)
