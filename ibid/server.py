"""Local HTTP API and the web interface (127.0.0.1 only, with a per-launch token)."""
from __future__ import annotations

import asyncio
import json
import os
import urllib.parse
import signal
import platform
import re
import secrets
import socket
import subprocess
import time
import traceback
from collections import deque
from pathlib import Path

from fastapi import FastAPI, HTTPException, Request
from fastapi.responses import FileResponse, HTMLResponse, JSONResponse, PlainTextResponse, StreamingResponse
from fastapi.staticfiles import StaticFiles
from pydantic import BaseModel

from . import __version__
from .config import Settings
from .engine import DEPTHS, EFFORTS, LANGUAGES, LENGTHS, MODELS, SCOPES, draft_profile, explain_stream, fallback_title, scratchpad_stream, make_title, run_turn
from .library import Library, LibraryError
from .maintenance import Maintenance, pick
from .memory import NEEDS_APPROVAL, PROVENANCES, brief, infer_controls
from . import vault
from .records import DEVICE, Store

STATIC = Path(__file__).parent / "static"
STANDARD = {"depth": "standard", "language": "standard", "length": "paragraph", "scope": "workspace"}

INDEX_KEYS = {
    # key: (label, kind, options, needs_rebuild)
    "PDF_DIR": ("PDF folder", "path", None, False),
    "EMBED_MODEL": ("Embedding model", "choice+", ["bge-m3", "nomic-embed-text"], True),
    "COVERAGE": ("Coverage", "choice", ["whole", "first20", "custom"], True),
    "PDF_MAX_PAGES": ("Max pages per PDF (custom coverage)", "int", None, True),
    "MAX_CHUNKS": ("Max passages per item (custom coverage)", "int", None, True),
    "NOTES_ENABLED": ("Index my vault's notes", "choice", ["yes", "no"], False),
    "VAULT_DIR": ("Vault folder", "path", None, False),
    "NOTES_EXCLUDE": ("Vault folders to skip (comma-separated)", "text", None, False),
    "OCR_ENABLED": ("OCR scanned PDFs (one Mac only)", "choice", ["yes", "no"], False),
    "OCR_LANGS": ("OCR languages (Tesseract codes, joined by +)", "text", None, False),
    "BACKUP_ENABLED": ("Keep originals before OCR", "choice", ["yes", "no"], False),
    "BACKUP_DIR": ("Backup folder", "path", None, False),
    "SCHEDULE": ("Automatic updates", "choice", ["manual", "daily", "twice-daily", "weekly"], False),
    "RUN_WEEKDAY": ("Weekly run day (0 = Sunday)", "int", None, False),
    "RUN_HOUR": ("Run hour (0-23)", "int", None, False),
    "RUN_AT_LOGIN": ("Also run at login", "choice", ["yes", "no"], False),
}


class NewWorkspace(BaseModel):
    title: str
    tags: list[str] = []
    items: list[str] = []


class Sources(BaseModel):
    tags: list[str] | None = None
    add: list[str] = []
    remove: list[str] = []
    restore: bool = False   # drop every item added or removed by hand: back to what the tags bring in


class Ask(BaseModel):
    question: str
    conversation_id: str | None = None
    depth: str = "standard"
    language: str = "standard"
    scope: str = "workspace"
    length: str = "paragraph"
    voice: str = ""
    notes: bool = False
    model: str = ""
    effort: str = ""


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


class NewConv(BaseModel):
    context: list = []


class AskConv(BaseModel):
    question: str
    conversation_id: str | None = None
    context: list = []
    depth: str = "standard"
    language: str = "standard"
    length: str = "paragraph"
    voice: str = ""


class PromptIn(BaseModel):
    name: str
    body: str


class FileIn(BaseModel):
    name: str
    text: str = ""
    base64: str = ""


class Controls(BaseModel):
    controls: dict


class Appearance(BaseModel):
    accent: str | None = None
    font: str | None = None
    theme: str | None = None
    font_size: str | None = None
    notices: str | None = None
    icon_color: str | None = None
    response_font: str | None = None
    cite_color: str | None = None
    transcript_width: str | None = None
    icon_font: str | None = None
    voice_searches: int | None = None


class DraftRequest(BaseModel):
    previous: str = ""   # a draft that stopped when its searches ran out: go on from it


class IndexSetting(BaseModel):
    key: str
    value: str


class MemoryIn(BaseModel):
    provenance: str
    text: str
    evidence: str = ""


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


class UiPref(BaseModel):
    key: str
    value: dict | list | str


class Feedback(BaseModel):
    text: str
    client_log: list = []
    view: dict = {}


def clean_controls(c: dict | None, keep_web: bool = False) -> dict:
    c = c or {}
    out = {"depth": c.get("depth") if c.get("depth") in DEPTHS else None,
           "language": c.get("language") if c.get("language") in LANGUAGES else None,
           "length": c.get("length") if c.get("length") in LENGTHS else None,
           "scope": c.get("scope") if c.get("scope") in SCOPES and (keep_web or c.get("scope") != "web") else None}
    out = {k: v for k, v in out.items() if v}
    if isinstance(c.get("voice"), str):
        out["voice"] = c["voice"]
    if isinstance(c.get("notes"), bool):
        out["notes"] = c["notes"]
    for k, allowed in (("model", MODELS), ("effort", EFFORTS)):
        if c.get(k) in allowed:
            out[k] = c[k]
    return out


def slugify(name: str) -> str:
    s = re.sub(r"[^\w]+", "-", name.strip().lower(), flags=re.U).strip("-")
    return s or "voice"


def create_app(settings: Settings | None = None, token: str | None = None) -> FastAPI:
    settings = settings or Settings()
    store = Store(settings["data_dir"], settings["sync_dir"])
    library = Library(settings.tool_path("zotero_cli"), settings["zotero_mcp_config"])
    token = token or secrets.token_urlsafe(24)
    events: deque = deque(maxlen=1500)  # the server's side of a feedback report

    log_dir = Path(settings["data_dir"]) / "logs"
    log_dir.mkdir(parents=True, exist_ok=True)
    for old in log_dir.glob("activity-*.jsonl"):  # keep two weeks
        if old.stat().st_mtime < time.time() - 14 * 86400:
            old.unlink(missing_ok=True)

    def log(event: str, msg: str = "", level: str = "info", **info):
        """One line of the running log: kept in memory for feedback reports and appended to the day's file.
        `msg` is the human-readable sentence shown in Settings → Activity."""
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

    def get_ws(wid: str) -> dict:
        """A workspace, or a built-in space for conversations outside any workspace: "library" or "web"."""
        if wid in ("library", "web", "notes"):
            return {"id": wid, "title": {"library": "Library", "web": "Web", "notes": "Notes"}[wid], "rule": {}, "virtual": True,
                    "manifest": {"tags": [], "items": {}},
                    "defaults": {"controls": settings.get(f"{wid}_defaults") or {}}}
        return store.workspace(wid) or _404()
    app = FastAPI(title="Ibid.", docs_url=None, redoc_url=None)
    app.state.token, app.state.store, app.state.library, app.state.settings = token, store, library, settings
    log("server.start", f"Ibid. {__version__} started on {DEVICE}", version=__version__, device=DEVICE)

    @app.middleware("http")
    async def check_token(request: Request, call_next):
        given = request.headers.get("x-rc-token") or (
            request.query_params.get("t") if request.url.path.endswith(".png") else None)  # <img> can't send headers
        if request.url.path.startswith("/api/") and given != token:
            return JSONResponse({"detail": "Missing or wrong token. Open the address the app printed."}, status_code=401)
        t0 = time.time()
        try:
            resp = await call_next(request)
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
    async def page():
        html = (STATIC / "index.html").read_text(encoding="utf-8").replace("{{V}}", __version__)
        return HTMLResponse(html, headers={"Cache-Control": "no-cache"})

    # ---------- status ----------

    @app.get("/api/status")
    async def status():
        new = store.ingest()
        if new:
            log("sync.ingest", f"{new} change(s) arrived from your other Mac", records=new)
        job = maint.job
        return {"records_ingested": new, "pending_downloads": store.pending_downloads,
                "index_busy": library.index_busy(), "update_running": library.update_running(),
                "read_copy": bool(library.read_copy()), "sync_dir": settings["sync_dir"], "version": __version__,
                "notes": library.notes_info(),
                "maintenance": job["title"] if job and not job.get("finished") else None,
                "engine": "test" if os.environ.get("RC_FAKE_ENGINE") == "1" else (settings.claude_cli or "claude not found")}

    # ---------- tags and workspaces ----------

    @app.get("/api/tags")
    async def tags(pattern: str = "*"):
        try:
            return {"tags": await asyncio.to_thread(library.list_tags, pattern)}
        except LibraryError as e:
            raise HTTPException(502, str(e))

    def rule_of(body: NewWorkspace) -> dict:
        return {"tags": [t for t in body.tags if t.strip()], "include": list(dict.fromkeys(body.items)), "exclude": []}

    @app.post("/api/tags/preview")
    async def preview(body: NewWorkspace):
        try:
            m = await asyncio.to_thread(library.resolve, rule_of(body))
        except LibraryError as e:
            raise HTTPException(502, str(e))
        return {"tags": m["tags"], "unmatched_tags": m["unmatched_tags"], "n_items": len(m["items"]),
                "sample": [{"key": k, **v} for k, v in list(m["items"].items())[:30]]}

    @app.get("/api/workspaces")
    async def workspaces():
        store.ingest()
        return [{k: v for k, v in w.items() if k != "manifest"} | {"tags": w["manifest"].get("tags", []),
                "n_added": len(w["rule"].get("include", [])), "n_removed": len(w["rule"].get("exclude", []))}
                for w in store.workspaces()]

    @app.post("/api/workspaces")
    async def create_workspace(body: NewWorkspace):
        if not body.title.strip():
            raise HTTPException(400, "A name is required.")
        rule = rule_of(body)
        try:
            m = await asyncio.to_thread(library.resolve, rule)
        except LibraryError as e:
            raise HTTPException(502, str(e))
        if not m["items"]:
            raise HTTPException(400, "Add at least one tag with items, or one item.")
        ws = store.create_workspace(body.title.strip(), rule, m)
        return {"id": ws["id"], "n_items": ws["n_items"], "unmatched_tags": m["unmatched_tags"]}

    def refresh_one(ws: dict, rule: dict | None = None) -> dict:
        rule = rule or ws["rule"]
        m = library.resolve(rule)
        old, new = set(ws["manifest"].get("items", {})), set(m["items"])
        store.update_workspace(ws["id"], manifest=m, **({"rule": rule} if rule is not ws["rule"] else {}))
        gone, flagged = old - new, 0
        for mem in store.memories(ws["id"]):
            lost = [e["key"] for e in mem["evidence"] if e["key"] in gone]
            if lost and not mem["flagged"]:
                store.update_memory(mem["id"], flagged=True,
                                    flag_reason=f"source {', '.join(lost)} is no longer in this workspace")
                flagged += 1
        return {"n_items": len(new), "added": len(new - old), "removed": len(gone), "flagged": flagged}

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

    @app.post("/api/workspaces/{wid}/refresh")
    async def refresh(wid: str):
        ws = store.workspace(wid) or _404()
        try:
            return await asyncio.to_thread(refresh_one, ws)
        except LibraryError as e:
            raise HTTPException(502, str(e))

    @app.put("/api/workspaces/{wid}/sources")
    async def ws_sources(wid: str, body: Sources):
        """Change a workspace's tags, add items one by one, or remove items (even ones its tags bring in)."""
        ws = store.workspace(wid) or _404()
        old = ws["rule"]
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
        try:
            r = await asyncio.to_thread(refresh_one, ws, rule)
        except LibraryError as e:
            raise HTTPException(502, str(e))
        log("workspace.sources", workspace=wid, add=len(body.add), remove=len(body.remove), restore=body.restore, **r)
        return r

    @app.get("/api/collections/items")
    async def collection_items(tag: str):
        try:
            m = await asyncio.to_thread(library.resolve_tags, [tag])
        except LibraryError as e:
            raise HTTPException(502, str(e))
        return sorted(({"key": k, **v} for k, v in m["items"].items()), key=lambda x: (x.get("authors") or "", x.get("year") or ""))

    @app.get("/api/library/search")
    async def library_search(q: str = "", within: str = ""):
        """Zotero search with /author: /year: /title: /collection: /type:. `within` = a context's id: only its items.
        /collection: names a Zotero tag (any case) or a context by its name."""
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
                    tags = await asyncio.to_thread(library.list_tags, name)
                    exact = next((t["tag"] for t in tags if t["tag"].lower() == name.lower()), None)
                    filters["collection"] = exact or (tags[0]["tag"] if len(tags) == 1 else name)
                except LibraryError:
                    pass
        if len(free) < 2 and not any(v for k, v in filters.items() if k != "keys") and "keys" not in filters:
            return []
        try:
            return await asyncio.to_thread(library.search_items, free, 25, filters)
        except LibraryError as e:
            raise HTTPException(502, str(e))

    page_cache = Path(settings["data_dir"]) / "page-cache"

    @app.get("/api/items/{key}/pdf")
    async def item_pdf(key: str):
        if not re.fullmatch(r"[A-Z0-9]{8}", key):
            _404()
        att = await asyncio.to_thread(library.pdf_attachment, key)
        return {"attachment": att[0] if att else None}

    @app.get("/api/items/{key}/open")
    async def item_open(key: str, page: str = ""):
        """How to open an item: its file (PDF or EPUB) and the Zotero link that opens it in Zotero's reader,
        at the page for a PDF."""
        if not re.fullmatch(r"[A-Z0-9]{8}", key):
            _404()
        att = await asyncio.to_thread(library.attachment, key)
        info = {"title": "", "authors": "", "year": ""}
        try:
            from .library import item_summary
            got = await asyncio.to_thread(library._local_items, [key])
            if got:
                info = item_summary(got[0][1])
        except Exception:
            pass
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
    async def item_passage(key: str, page: int):
        """The text at a citation's location, for a file there's no page picture of (an EPUB)."""
        if not re.fullmatch(r"[A-Z0-9]{8}", key) or page < 1:
            _404()
        try:
            return {"text": await asyncio.to_thread(library.read_pages, key, page, page)}
        except LibraryError as e:
            raise HTTPException(404, str(e))

    # ---------- whether each source can be used right now ----------

    @app.post("/api/explain")
    async def explain(body: dict):
        """ELI15 on a passage the researcher selected, streamed. The researcher's own skill named ELI15, if any,
        replaces the built-in instructions."""
        passage = str(body.get("text", "")).strip()[:6000]
        if not passage:
            raise HTTPException(400, "Select some text first.")
        around = str(body.get("around", ""))[:4000]
        mine = next((p for p in store.prompts() if p["name"].strip().lower().replace(" ", "") in ("eli15", "eli5")), None)
        try:
            age = int(body.get("age", 15))
        except (TypeError, ValueError):
            age = 15
        age = age if age in (5, 10, 15, 20) else 15

        async def gen():
            try:
                async for piece in explain_stream(settings, passage, around, mine["body"] if mine else "", age):
                    yield _sse({"type": "text", "text": piece})
                yield _sse({"type": "done"})
            except Exception as e:
                log("explain.error", f"ELI{age} failed: {e}", level="error")
                yield _sse({"type": "error", "text": f"Couldn't explain it: {e}"})
        log("explain", f"ELI{age} on {len(passage)} characters")
        return StreamingResponse(gen(), media_type="text/event-stream")

    @app.post("/api/scratchpad")
    async def scratchpad(body: dict):
        """/scratchpad <instruction>: text to append to a conversation's scratch pad, streamed. The pad itself lives in
        the app; the conversation so far is read here."""
        instruction = str(body.get("instruction", "")).strip()[:4000]
        if not instruction:
            raise HTTPException(400, "Say what to put in the scratch pad, e.g. /scratchpad list what I still need to read.")
        cid = str(body.get("conversation_id") or "")
        transcript = [{"role": m["role"], "content": m["content"]} for m in store.messages(cid)] if cid and store.conversation(cid) else []
        pad = str(body.get("pad", ""))[:20000]

        async def gen():
            try:
                async for piece in scratchpad_stream(settings, instruction, transcript, pad):
                    yield _sse({"type": "text", "text": piece})
                yield _sse({"type": "done"})
            except Exception as e:
                log("scratchpad.error", f"Scratch pad failed: {e}", level="error")
                yield _sse({"type": "error", "text": f"Couldn't write to the scratch pad: {e}"})
        log("scratchpad", "Scratch pad: " + instruction[:80])
        return StreamingResponse(gen(), media_type="text/event-stream")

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

    @app.get("/api/items/{key}/page/{page}.png")
    async def item_page(key: str, page: int):
        if not re.fullmatch(r"[A-Z0-9]{8}", key) or page < 1:
            _404()
        out = await asyncio.to_thread(library.render_page, key, page, page_cache)
        if not out:
            raise HTTPException(404, "No PDF page to show.")
        return FileResponse(out, media_type="image/png", headers={"Cache-Control": "private, max-age=86400"})

    @app.patch("/api/workspaces/{wid}/defaults")
    async def ws_defaults(wid: str, body: Controls):
        ws = get_ws(wid)
        if ws.get("virtual"):
            settings.save(**{f"{wid}_defaults": clean_controls(body.controls)})
            return {"ok": True}
        store.update_workspace(wid, defaults={**ws["defaults"], "controls": clean_controls(body.controls)})
        return {"ok": True}

    @app.patch("/api/workspaces/{wid}")
    async def rename_workspace(wid: str, body: Rename):
        store.workspace(wid) or _404()
        t = body.title.strip()[:80]
        if not t:
            raise HTTPException(400, "A context needs a name.")
        store.update_workspace(wid, title=t)
        return {"ok": True, "title": t}

    @app.delete("/api/workspaces/{wid}")
    async def delete(wid: str):
        store.workspace(wid) or _404()
        store.delete_workspace(wid)
        return {"ok": True}

    @app.get("/api/workspaces/{wid}/items")
    async def ws_items(wid: str):
        ws = store.workspace(wid) or _404()
        m = ws["manifest"]
        return {"rule": ws["rule"], "items": [{"key": k, **v} for k, v in m.get("items", {}).items()],
                "excluded": [{"key": k, **v} for k, v in m.get("excluded", {}).items()]}

    # ---------- conversations ----------

    @app.get("/api/workspaces/{wid}/conversations")
    async def conversations(wid: str):
        store.ingest()
        return store.conversations(wid)

    @app.patch("/api/conversations/{cid}")
    async def update_conv(cid: str, body: ConvUpdate):
        store.conversation(cid) or _404()
        fields = {k: v for k, v in body.model_dump().items() if v is not None}
        if "title" in fields:
            fields["title"] = fields["title"].strip()[:60] or "Untitled"
        if "controls" in fields:
            fields["controls"] = clean_controls(fields["controls"])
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

    # Anthropic rate-limits this endpoint, so: one request per 5 minutes at most (a forced refresh after 60 s),
    # the last good reading kept when a request fails, and a longer wait after a refusal.
    usage_cache = {"t": 0, "v": None, "good": None, "until": 0}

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

    def fetch_usage() -> dict:
        import urllib.error
        import urllib.request
        tok = claude_token()
        if not tok:
            return {"error": "Not signed in to Claude Code on this Mac (run claude once)."}
        req = urllib.request.Request("https://api.anthropic.com/api/oauth/usage",
                                     headers={"Authorization": f"Bearer {tok}", "anthropic-beta": "oauth-2025-04-20",
                                              "User-Agent": "ibid"})
        try:
            with urllib.request.urlopen(req, timeout=10) as r:
                d = json.loads(r.read().decode())
        except urllib.error.HTTPError as e:
            if e.code == 429:
                wait = int(e.headers.get("retry-after") or 600)
                usage_cache["until"] = time.time() + max(wait, 300)
                return {"error": "Anthropic asked Ibid. to check less often; it will try again in a few minutes."}
            if e.code == 401:
                # Claude Code's sign-in token has expired; Claude Code renews it the next time it runs (an answer here does).
                return {"error": "Claude Code's sign-in has expired. It renews with your next question (or run claude once in Terminal)."}
            return {"error": f"Couldn't read your plan's usage (HTTP {e.code})."}
        except Exception as e:
            return {"error": f"Couldn't read your plan's usage ({e})."}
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
        due = (age > 300 or (force and age > 60)) and now > usage_cache["until"]
        if due or usage_cache["v"] is None:
            v = await asyncio.to_thread(fetch_usage)
            usage_cache["t"] = now
            if "error" not in v:
                usage_cache["good"] = v
            elif usage_cache["good"]:
                v = {**usage_cache["good"], "stale": v["error"]}
            usage_cache["v"] = v
        return usage_cache["v"]

    @app.get("/api/workspaces/{wid}/search")
    async def search(wid: str, q: str = ""):
        get_ws(wid)
        return store.search(wid, q.strip()) if q.strip() else []

    @app.get("/api/conversations/{cid}/messages")
    async def messages(cid: str):
        store.ingest()
        return store.messages(cid)

    @app.post("/api/workspaces/{wid}/ask")
    async def ask(wid: str, body: Ask):
        ws = get_ws(wid)
        q = body.question.strip()
        if not q:
            raise HTTPException(400, "Empty question.")
        if (body.depth not in DEPTHS or body.language not in LANGUAGES or body.scope not in SCOPES
                or body.length not in LENGTHS):
            raise HTTPException(400, "Unknown depth, language, scope or length.")
        controls = {"depth": body.depth, "language": body.language, "length": body.length, "scope": body.scope,
                    "voice": body.voice, "notes": body.notes,
                    "model": body.model if body.model in MODELS else "", "effort": body.effort if body.effort in EFFORTS else ""}
        changed_voice = False
        vm = re.match(r"^/voice(?::\s*|\s+)(\S+)\s*", q, re.I)
        if vm:  # "/voice deleuze ..." (the old "/voice:deleuze" still works) switches the conversation's voice from this question on
            slug = vm.group(1).lower()
            if slug in ("neutral", "none", "off"):
                controls["voice"] = ""
            else:
                v = store.voice(slug)
                if not v:
                    raise HTTPException(400, f"No voice “{slug}”. Voices: {', '.join(x['slug'] for x in store.voices()) or 'none yet'}.")
                controls["voice"] = v["id"]
            q = q[vm.end():].strip()
            changed_voice = True
            if not q:
                raise HTTPException(400, "Add a question after the voice.")
        voice = store.voice(controls["voice"]) if controls.get("voice") else None
        if controls.get("voice") and not voice:
            controls["voice"] = ""
        controls, changed, as_default = infer_controls(q, controls)
        if changed_voice:
            changed.append("voice")
        notes_only = wid == "notes"
        if notes_only:
            controls["notes"] = True  # the Notes area: your notes only
        if wid == "web":
            controls["scope"] = "web"  # the Web area: every question may use the web
        elif ws.get("virtual") and controls["scope"] == "workspace":
            controls["scope"] = "library"  # outside a workspace, the whole library is the narrowest scope
        cid = body.conversation_id
        if not cid or not store.conversation(cid):
            cid = store.create_conversation(wid, fallback_title(q))["id"]
        store.update_conversation(cid, controls=clean_controls(controls, keep_web=wid == "web"))
        if as_default and ws.get("virtual"):
            settings.save(**{f"{wid}_defaults": clean_controls(controls)})
        elif as_default:
            store.update_workspace(wid, defaults={**ws["defaults"], "controls": clean_controls(controls)})
        history = store.messages(cid)
        store.add_message(cid, "user", q, dict(controls))
        mem_brief = brief(store.memories(wid, include_archived=False), q)
        log("ask.start", conversation=cid, controls=controls, changed=changed, brief_chars=len(mem_brief))

        async def stream():
            t0 = time.time()
            yield _sse({"type": "conversation", "id": cid})
            if changed:
                yield _sse({"type": "controls", "controls": controls, "changed": changed, "default": as_default})
            saved = False
            try:
                async for ev in run_turn(settings, library, ws, history, q, controls["depth"], controls["language"],
                                         controls["scope"], controls["length"], mem_brief, voice,
                                         controls.get("notes", False), notes_only,
                                         model=controls.get("model", ""), effort=controls.get("effort", "")):
                    if ev["type"] == "done":
                        usage_cache["t"] = 0   # the answer may have renewed the sign-in: read usage afresh
                        log("ask.done", f"Answered in {round(time.time() - t0)} s ({ev['run'].get('searches', 0)} searches, "
                            f"{len(ev['run'].get('sources', []))} sources)" + ("" if ev["answer"] else " — no answer"),
                            "info" if ev["answer"] else "warn", conversation=cid, s=round(time.time() - t0, 1), chars=len(ev["answer"] or ""),
                            searches=ev["run"].get("searches"), stop=ev["run"].get("stop"))
                        if ev["answer"]:
                            mid = store.add_message(cid, "assistant", ev["answer"], ev["run"])["id"]
                            ev["message_id"] = mid
                            saved = True
                            entries = []
                            for p in ev["run"].get("memory_proposals", []):
                                approved = p["researcher_asked"] or False
                                entries.append(store.add_memory(
                                    wid, p["provenance"], p["text"], kind=p["kind"],
                                    state="approved" if approved else "proposed", evidence=p["evidence"],
                                    origin={"conversation_id": cid, "message_id": mid}))
                            if entries:
                                ev["memory"] = entries
                    else:
                        log("ask.event", type=ev["type"], step=ev.get("kind"), text=(ev.get("text") or "")[:200])
                    yield _sse(ev)
            except Exception as e:  # keep the question; report the failure
                log("ask.exception", f"The question failed: {type(e).__name__}: {e}", "error", error=f"{type(e).__name__}: {e}", trace=traceback.format_exc()[-2000:])
                yield _sse({"type": "error", "text": f"{type(e).__name__}: {e}"})
            if not saved:
                yield _sse({"type": "status", "text": "No answer was saved for this question."})
                return
            try:  # revise the topic after every answer
                title = await make_title(settings, store.messages(cid))
                conv = store.conversation(cid)
                if title and conv and title != conv["title"]:
                    store.update_conversation(cid, title=title)
                    yield _sse({"type": "title", "id": cid, "text": title})
            except Exception as e:
                log("title.error", f"Couldn't update the conversation's topic: {e}", "warn", error=f"{type(e).__name__}: {e}")

        return StreamingResponse(stream(), media_type="text/event-stream",
                                 headers={"Cache-Control": "no-cache", "X-Accel-Buffering": "no"})

    # =====================================================================
    # conversations with a Context: what each conversation may draw on
    # =====================================================================

    att_dir = Path(settings["sync_dir"]) / "attachments"
    KINDS = {"context", "collection", "library", "web", "vault", "note", "conversation", "prompt", "file"}

    def clean_context(ctx: list) -> list:
        out, seen = [], set()
        for a in ctx or []:
            if not isinstance(a, dict) or a.get("type") not in KINDS:
                continue
            a = {k: v for k, v in a.items() if k in ("type", "id", "path", "title", "name")}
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
            parts.append(("Researcher: " if m["role"] == "user" else "Ibid.: ") + m["content"])
        return "\n\n".join(parts)[:limit]

    def conv_excerpt(cid: str) -> str:
        msgs, c = store.messages(cid), store.conversation(cid)
        if not c or not msgs:
            return ""
        q = next((m["content"] for m in msgs if m["role"] == "user"), "")
        a = next((m["content"] for m in reversed(msgs) if m["role"] == "assistant"), "")
        return f"- “{c['title']}” (id {cid}, {len(msgs)} messages). First question: {q[:300]} … Latest answer: {a[:500]}"

    def vault_dir() -> Path | None:
        n = library.notes_info()
        v = n.get("vault") if n else ""
        if not v:
            conf = Path.home() / ".config/corpus-query/index.conf"
            v = _read_shell_conf(conf, ["VAULT_DIR"]).get("VAULT_DIR", "") if conf.exists() else ""
        return Path(v) if v and Path(v).is_dir() else None

    def build_context(ctx: list, cid: str | None, question: str) -> dict:
        """Turns a conversation's attachments into what the engine gets: scope, items, text, tools."""
        items, mems, extra, readers, labels = {}, [], [], {}, []
        has = {a["type"] for a in ctx}
        ctx_ids = [a["id"] for a in ctx if a["type"] == "context"]
        others = [c for c in store.all_conversations() if c["id"] != cid]
        readable = set()
        for wid in ctx_ids:
            w = store.workspace(wid)
            if not w:
                continue
            labels.append(w["title"])
            items.update(w["manifest"].get("items", {}))
            mems += store.memories(wid, include_archived=False)
            linked = [c for c in others if any(a.get("type") == "context" and a.get("id") == wid for a in c["context"])][:12]
            if linked:
                extra.append(f"EARLIER CONVERSATIONS IN THE CONTEXT “{w['title']}” (read any in full with read_conversation):\n"
                             + "\n".join(filter(None, (conv_excerpt(c["id"]) for c in linked))))
                readable.update(c["id"] for c in linked)
        cols = [a["id"] for a in ctx if a["type"] == "collection" and a.get("id")]
        if cols:  # Zotero tags, called collections in Ibid.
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
            if a["type"] == "prompt":
                pr = store.prompt(a.get("id", ""))
                if pr:
                    extra.append(f"INSTRUCTIONS FROM THE RESEARCHER — “{pr['name']}” (follow them unless they conflict with the rules above):\n{pr['body']}")
        scope = "web" if "web" in has else "library" if "library" in has else "workspace"
        zotero = bool({"web", "library"} & has or ctx_ids or cols)
        if {"library", "web"} & has:
            labels.insert(0, "Library" + (" + web" if "web" in has else ""))
        if "vault" in has:
            labels.append("Vault")
        ws = {"id": ctx_ids[0] if ctx_ids else (cid or "conversation"), "title": " + ".join(labels) or "this conversation",
              "manifest": {"tags": [], "items": items}, "rule": {}, "defaults": {}}
        return {"ws": ws, "scope": scope, "notes": "vault" in has, "notes_only": has <= {"vault", "note", "prompt", "file", "conversation"} and "vault" in has,
                "extra": "\n\n".join(extra), "readers": readers, "no_library": not zotero,
                "brief": brief(mems, question), "memory_home": ctx_ids[0] if ctx_ids else cid}

    @app.get("/api/conversations")
    async def all_convs():
        store.ingest()
        return store.all_conversations()

    @app.get("/api/conversations/search")
    async def conv_search(q: str = ""):
        return store.search_all(q.strip()) if q.strip() else []

    @app.post("/api/conversations")
    async def conv_new(body: NewConv):
        c = store.create_conversation("", "New conversation")
        store.update_conversation(c["id"], context=clean_context(body.context) or [{"type": "library"}])
        return store.conversation(c["id"])

    @app.get("/api/conversations/{cid}/memory")
    async def conv_memory(cid: str):
        c = store.conversation(cid) or _404()
        out = []
        for a in c["context"]:
            if a.get("type") == "context":
                out += store.memories(a["id"])
        return out + store.memories(cid)

    @app.post("/api/ask")
    async def ask_conv(body: AskConv):
        q = body.question.strip()
        if not q:
            raise HTTPException(400, "Empty question.")
        if body.depth not in DEPTHS or body.language not in LANGUAGES or body.length not in LENGTHS:
            raise HTTPException(400, "Unknown depth, language or length.")
        cid = body.conversation_id if body.conversation_id and store.conversation(body.conversation_id) else None
        controls = {"depth": body.depth, "language": body.language, "length": body.length, "voice": body.voice, "scope": "library"}
        changed_voice = False
        vm = re.match(r"^/voice(?::\s*|\s+)(\S+)\s*", q, re.I)
        if vm:
            slug = vm.group(1).lower()
            if slug in ("neutral", "none", "off"):
                controls["voice"] = ""
            else:
                v = store.voice(slug)
                if not v:
                    raise HTTPException(400, f"No voice “{slug}”. Voices: {', '.join(x['slug'] for x in store.voices()) or 'none yet'}.")
                controls["voice"] = v["id"]
            q = q[vm.end():].strip()
            changed_voice = True
            if not q:
                raise HTTPException(400, "Add a question after the voice.")
        voice = store.voice(controls["voice"]) if controls.get("voice") else None
        # The conversation's settings are defaults: "elaborate", "briefly" and the like change this answer only.
        saved_controls = dict(controls)
        controls, once, _ = infer_controls(q, controls)
        once = [c for c in once if c != "scope"]
        changed = ["voice"] if changed_voice else []
        if not cid:
            cid = store.create_conversation("", fallback_title(q))["id"]
            store.update_conversation(cid, context=clean_context(body.context) or [{"type": "library"}])
        ctx = clean_context(store.conversation(cid)["context"])
        store.update_conversation(cid, controls=clean_controls({k: v for k, v in saved_controls.items() if k != "scope"}))
        bc = await asyncio.to_thread(build_context, ctx, cid, q)
        history = store.messages(cid)
        store.add_message(cid, "user", q, {**controls, "context": ctx})
        log("ask.start", conversation=cid, context=[a["type"] for a in ctx], scope=bc["scope"], extra_chars=len(bc["extra"]),
            no_library=bc["no_library"])

        async def stream():
            t0 = time.time()
            yield _sse({"type": "conversation", "id": cid})
            if changed or once:
                # controls: the conversation's (saved) settings; answer: this answer's, with the one-off changes in "once".
                yield _sse({"type": "controls", "controls": saved_controls, "changed": changed, "once": once, "answer": controls, "default": False})
            saved = False
            try:
                async for ev in run_turn(settings, library, bc["ws"], history, q, controls["depth"], controls["language"],
                                         bc["scope"], controls["length"], bc["brief"], voice, bc["notes"], bc["notes_only"],
                                         bc["extra"], bc["readers"], bc["no_library"]):
                    if ev["type"] == "done":
                        usage_cache["t"] = 0   # the answer may have renewed the sign-in: read usage afresh
                        log("ask.done", f"Answered in {round(time.time() - t0)} s ({ev['run'].get('searches', 0)} searches, "
                            f"{len(ev['run'].get('sources', []))} sources)" + ("" if ev["answer"] else " — no answer"),
                            "info" if ev["answer"] else "warn", conversation=cid, s=round(time.time() - t0, 1))
                        if ev["answer"]:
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
                    yield _sse(ev)
            except Exception as e:
                log("ask.exception", f"The question failed: {type(e).__name__}: {e}", "error", trace=traceback.format_exc()[-2000:])
                yield _sse({"type": "error", "text": f"{type(e).__name__}: {e}"})
            if not saved:
                yield _sse({"type": "status", "text": "No answer was saved for this question."})
                return
            try:
                title = await make_title(settings, store.messages(cid))
                c2 = store.conversation(cid)
                if title and c2 and title != c2["title"]:
                    store.update_conversation(cid, title=title)
                    yield _sse({"type": "title", "id": cid, "text": title})
            except Exception as e:
                log("title.error", f"Couldn't update the conversation's topic: {e}", "warn")

        return StreamingResponse(stream(), media_type="text/event-stream",
                                 headers={"Cache-Control": "no-cache", "X-Accel-Buffering": "no"})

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
            raise HTTPException(400, "That file has no text Ibid. can read.")
        att_dir.mkdir(parents=True, exist_ok=True)
        fid = time.strftime("%Y%m%d%H%M%S") + "-" + secrets.token_hex(3)
        (att_dir / f"{fid}.txt").write_text(text, encoding="utf-8")
        (att_dir / f"{fid}.json").write_text(json.dumps({"name": body.name, "chars": len(text)}), encoding="utf-8")
        log("file.add", f"Attached file “{body.name}” ({len(text):,} characters)", file=fid)
        return {"type": "file", "id": fid, "name": body.name, "chars": len(text)}

    # ---------- Obsidian notes, attached one by one ----------

    @app.get("/api/vault/search")
    async def vault_search(q: str = ""):
        """Notes to attach: titles that match, then notes whose text matches, from Obsidian itself."""
        name = settings.get("vault_name") or ""
        q = q.strip()
        try:
            paths = await asyncio.to_thread(vault.files, name)
            out = [{"path": rel, "title": Path(rel).stem, "why": rel} for rel in paths if not q or q.lower() in rel.lower()][:25]
            if q and len(q) >= 3:
                seen = {o["path"] for o in out}
                for h in await asyncio.to_thread(vault.search, q, name, 15):
                    if h["path"] not in seen:
                        out.append({"path": h["path"], "title": h["title"], "why": h["text"][:120] or h["path"]})
                        seen.add(h["path"])
            return out
        except vault.VaultError as e:
            raise HTTPException(400, str(e))

    # ---------- the vault, chosen among the ones Obsidian knows ----------

    @app.get("/api/vaults")
    async def vaults_list():
        if not vault.cli():
            return {"cli": False, "vaults": [], "selected": settings.get("vault_name") or ""}
        try:
            names = await asyncio.to_thread(vault.vaults)
        except vault.VaultError as e:
            return {"cli": True, "vaults": [], "selected": settings.get("vault_name") or "", "error": str(e)}
        return {"cli": True, "vaults": names, "selected": settings.get("vault_name") or ""}

    @app.post("/api/vaults/select")
    async def vaults_select(body: dict):
        name = str(body.get("name", "")).strip()
        settings.save(vault_name=name)
        shown = name or "Obsidian's active vault"
        log("vault.select", f"Vault: {shown}")
        # The notes index reads files to embed them: point it at the vault Obsidian reports.
        where = await asyncio.to_thread(vault.path, name)
        if where:
            try:
                await set_index_setting(IndexSetting(key="VAULT_DIR", value=where))
            except HTTPException as e:
                log("vault.select", f"The notes index couldn't be pointed at {where}: {e.detail}", level="warn")
        return {"ok": True, "selected": name, "path": where}

    # ---------- memory ----------

    @app.get("/api/workspaces/{wid}/memory")
    async def memory_list(wid: str):
        get_ws(wid)
        store.ingest()
        return store.memories(wid)

    @app.post("/api/workspaces/{wid}/memory")
    async def memory_add(wid: str, body: MemoryIn):
        get_ws(wid)
        if body.provenance not in PROVENANCES or not body.text.strip():
            raise HTTPException(400, "Choose a kind and write the entry.")
        evidence = [{"key": k, "page": p or None, "access": "manual"}
                    for k, p in re.findall(r"\[?([A-Z0-9]{8})\]?(?:\s*p+\.?\s*([\w–-]+))?", body.evidence)]
        return store.add_memory(wid, body.provenance, " ".join(body.text.split()), state="approved",
                                evidence=evidence, kind={"source_evidence": "source",
                                                         "assistant_synthesis": "concept"}.get(body.provenance,
                                                                                                "conversation"))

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
            text, exhausted, used = await draft_profile(settings, library, v, previous=(body.previous if body else ""))
        except Exception as e:
            raise HTTPException(500, f"Drafting failed: {type(e).__name__}: {e}")
        if not text:
            raise HTTPException(500, "The engine returned no profile.")
        return {"profile": text, "exhausted": exhausted, "searches": used}

    # ---------- appearance ----------

    @app.get("/api/appearance")
    async def appearance():
        return {"accent": settings["accent"], "font": settings.get("font") or "system", "theme": settings.get("theme") or "system", "font_size": settings.get("font_size") or "medium", "icon_color": settings.get("icon_color") or "#7a2a24", "response_font": settings.get("response_font") or "match", "cite_color": settings.get("cite_color") or "accent", "transcript_width": settings.get("transcript_width") or "narrow", "icon_font": settings.get("icon_font") or "serif", "voice_searches": int(settings.get("voice_searches") or 40), "notices": {"right": "top-right", "left": "top-left"}.get(settings.get("notices"), settings.get("notices")) or "top-right", "library_defaults": settings.get("library_defaults") or {},
                "web_defaults": settings.get("web_defaults") or {}}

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
            if body.response_font not in ("match", "system", "serif", "rounded", "mono"):
                raise HTTPException(400, "The response font is match, system, serif, rounded or mono.")
            settings.save(response_font=body.response_font)
        if body.transcript_width is not None:
            if body.transcript_width not in ("narrow", "wide"):
                raise HTTPException(400, "The transcript width is narrow or wide.")
            settings.save(transcript_width=body.transcript_width)
        if body.icon_color is not None:
            if body.icon_color != "accent" and not re.fullmatch(r"#[0-9a-fA-F]{6}", body.icon_color):
                raise HTTPException(400, "Use a color like #7a2a24, or accent.")
            settings.save(icon_color=body.icon_color.lower())
        if body.icon_font is not None:
            if body.icon_font not in ("system", "serif", "rounded", "mono"):
                raise HTTPException(400, "The icon font is system, serif, rounded or mono.")
            settings.save(icon_font=body.icon_font)
        if body.voice_searches is not None:
            if not 5 <= body.voice_searches <= 500:
                raise HTTPException(400, "Library searches per round: between 5 and 500.")
            settings.save(voice_searches=body.voice_searches)
        if body.notices is not None:
            if body.notices not in ("top-left", "top-center", "top-right", "middle-center"):
                raise HTTPException(400, "Notices go top-left, top-center, top-right or middle-center.")
            settings.save(notices=body.notices)
        return {"ok": True}

    # ---------- snapshot and maintenance ----------

    @app.get("/api/maintenance")
    async def maintenance_state():
        return await asyncio.to_thread(maint.state)

    @app.get("/api/maintenance/job")
    async def maintenance_job():
        return {"job": maint.job_only()}

    @app.post("/api/maintenance/update")
    async def maintenance_update():
        try:
            return maint.start_update(refresh_all)
        except RuntimeError as e:
            raise HTTPException(409, str(e))

    @app.post("/api/maintenance/cancel")
    async def maintenance_cancel():
        return {"ok": await asyncio.to_thread(maint.cancel)}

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
        return await asyncio.to_thread(library.running_jobs)

    @app.post("/api/index/jobs/stop")
    async def index_job_stop(body: dict):
        pid = int(body.get("pid", 0))
        if pid not in {j["pid"] for j in await asyncio.to_thread(library.running_jobs)}:
            raise HTTPException(400, "That process isn't an index update or OCR.")
        try:
            os.kill(pid, signal.SIGTERM)
        except OSError as e:
            raise HTTPException(400, f"Couldn't stop it: {e}")
        log("index.stop", f"Stopped process {pid} (an index update or OCR started outside Ibid.)")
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
            raise HTTPException(400, "Choose a snapshot file (.cqsnap).")
        return await asyncio.to_thread(maint.inspect, str(Path(body.path).expanduser()))

    @app.post("/api/snapshot/import")
    async def snapshot_import(body: PathIn):
        if not Path(body.path).expanduser().is_file():
            raise HTTPException(400, "Choose a snapshot file (.cqsnap).")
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

    @app.post("/api/activity/reveal")
    async def activity_reveal():
        if platform.system() == "Darwin":
            subprocess.run(["open", str(log_dir)])
        return {"folder": str(log_dir)}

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
              f"- Screen: {body.view.get('screen', '?')}; workspace: {body.view.get('workspace', '—')}; "
              f"conversation: {body.view.get('conversation', '—')}; busy: {body.view.get('busy')}",
              f"- Engine: {st['engine']}; index update running: {st['update_running']}; read copy: {st['read_copy']}; "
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
        stem = "Ibid-feedback-" + time.strftime("%Y%m%d-%H%M")
        doc = out / f"{stem}.md"
        doc.write_text(f"# Ibid. feedback ({len(mds)} report{'s' if len(mds) > 1 else ''})\n\nNewest first. Each report's full "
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
        log("feedback.export", f"Exported {len(mds)} report(s) to {z.name}", reports=len(mds))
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
        log("feedback.delete", f"Deleted {n} report(s)")
        return {"deleted": n}

    # ---------- interface preferences (hotkeys, layout, notices) ----------

    UI_KEYS = {"pins": list, "hotkeys": dict, "layout": dict, "notices_mode": str, "notices": str, "snapshot_dir": str, "convview": dict, "dictlang": str}

    @app.get("/api/ui")
    async def ui_prefs():
        return {k: settings.get(k) for k in UI_KEYS}

    @app.post("/api/ui")
    async def ui_set(body: UiPref):
        if body.key not in UI_KEYS or not isinstance(body.value, UI_KEYS[body.key]):
            raise HTTPException(400, "Unknown preference.")
        settings.save(**{body.key: body.value})
        return {"ok": True}

    # ---------- index settings (corpus-query is the source of truth) ----------

    def cq() -> str:
        return settings.tool_path("corpus_query")

    @app.get("/api/index/settings")
    async def index_settings():
        conf = Path.home() / ".config" / "corpus-query" / "index.conf"
        values = await asyncio.to_thread(_read_shell_conf, conf, list(INDEX_KEYS)) if conf.exists() else {}
        return {"available": conf.exists() and Path(cq()).exists(),
                "settings": [{"key": k, "label": lbl, "kind": kind, "options": opts, "needs_rebuild": rb,
                              "value": values.get(k, "")} for k, (lbl, kind, opts, rb) in INDEX_KEYS.items()]}

    @app.post("/api/index/settings")
    async def set_index_setting(body: IndexSetting):
        if body.key not in INDEX_KEYS:
            raise HTTPException(400, "Unknown setting.")
        try:
            p = await asyncio.to_thread(subprocess.run, [cq(), "index", "set", body.key, body.value], capture_output=True,
                                        text=True, env={**os.environ, "CQ_ASSUME_YES": "1"}, timeout=120)
        except subprocess.TimeoutExpired:
            raise HTTPException(504, "Saving the setting took too long; check Settings → Activity.")
        log("index.set", f"Index setting {body.key} set to {body.value}", key=body.key)
        if p.returncode != 0:
            raise HTTPException(400, (p.stderr or p.stdout).strip()[:500])
        return {"ok": True, "output": p.stdout.strip()[-1000:], "needs_rebuild": INDEX_KEYS[body.key][3]}

    @app.get("/api/index/status")
    async def index_status():
        # Detailed status opens the whole index and can take minutes on a large one; never block the app for it.
        try:
            p = await asyncio.to_thread(subprocess.run, [cq(), "index", "status"], capture_output=True, text=True,
                                        timeout=300)
            return {"text": (p.stdout or p.stderr).replace("corpus-query", "the index tool")}
        except FileNotFoundError:
            return {"text": "Ibid.'s index tool isn't installed. Run Ibid.'s install.sh again."}
        except subprocess.TimeoutExpired:
            return {"text": "The detailed status took more than 5 minutes (a large index, or an update holding it). The summary above is current."}

    return app


def _404():
    raise HTTPException(404, "Not found.")


def _sse(ev: dict) -> str:
    return f"data: {json.dumps(ev, ensure_ascii=False, default=str)}\n\n"


def _read_shell_conf(path: Path, keys: list[str]) -> dict:
    """corpus-query stores settings as shell assignments; let bash evaluate them."""
    script = 'source "$1"; shift; for k in "$@"; do printf "%s\\0%s\\0" "$k" "${!k-}"; done'
    p = subprocess.run(["bash", "-c", script, "_", str(path), *keys], capture_output=True, text=True,
                       env={"HOME": str(Path.home()), "PATH": "/usr/bin:/bin"}, timeout=20)
    parts = p.stdout.split("\0")
    return {parts[i]: parts[i + 1] for i in range(0, len(parts) - 1, 2)}
